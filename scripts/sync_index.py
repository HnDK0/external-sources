#!/usr/bin/env python3
"""
sync_index.py — генерация index.yaml из .lua плагинов.

Источник правды — .lua файлы. index.yaml полностью перегенерируется.
Нет .lua → нет записи в индексе.

Языковые папки определяются автоматически — любая папка в корне репо
у которой есть .lua файлы. Никакого хардкода языков.

refs/heads/<branch> (текущая ветка) вместо main — обходит кэш raw.githubusercontent.com,
файлы отдаются сразу без задержек. На main ссылки ведут на main.

SYNC_BASE_URL — переопределяет базовый URL целиком (без шаблона repo/branch).
Нужно для зеркала: тем же прогоном переписывается всё — url плагинов,
иконки, корневой индекс и README.

Плагины с полем status = "dead" в метаданных остаются в репозитории
(как рабочий пример / история), но не попадают в index.yaml.
"""

import os, re, sys, subprocess, hashlib
from pathlib import Path

# ── Совместимость вывода (Windows cp1251 и т.п. падает на ─ и кириллице) ──
try:
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
except Exception:
    pass

# ── Конфиг ────────────────────────────────────────────────────────────────────

RAW_BASE  = "https://raw.githubusercontent.com/{repo}/refs/heads/{branch}"
SKIP_DIRS = {".git", ".github", "scripts", "icons", "libs"}

# ── Автодетект языковых папок ─────────────────────────────────────────────────

def find_lang_dirs(root: Path) -> list[str]:
    """Возвращает папки в корне у которых есть .lua файлы, по алфавиту."""
    result = []
    for d in sorted(root.iterdir()):
        if not d.is_dir():
            continue
        if d.name in SKIP_DIRS or d.name.startswith("."):
            continue
        # локальные (gitignore) папки вроде test-sources не публикуются
        if subprocess.run(["git", "check-ignore", "-q", d.name], cwd=root).returncode == 0:
            continue
        if any(d.glob("*.lua")):
            result.append(d.name)
    return result

def get_lang_meta(lang_dir: str, dir_path: Path) -> tuple[str, str]:
    """
    Возвращает (lang_code, lang_name).
    Читает из существующего index.yaml если есть — иначе имя папки как fallback.
    """
    index_path = dir_path / "index.yaml"
    if index_path.exists():
        text = index_path.read_text(encoding="utf-8-sig")
        code_m = re.search(r'^language:\s*"([^"]+)"', text, re.MULTILINE)
        name_m = re.search(r'^name:\s*"([^"]+)"', text, re.MULTILINE)
        code = code_m.group(1) if code_m else lang_dir
        name = name_m.group(1) if name_m else lang_dir.capitalize()
        return code, name
    return lang_dir, lang_dir.capitalize()

# ── Репо ──────────────────────────────────────────────────────────────────────

def get_repo() -> str:
    repo = os.environ.get("GITHUB_REPOSITORY", "").strip()
    if repo:
        return repo
    try:
        remote = subprocess.check_output(
            ["git", "remote", "get-url", "origin"], stderr=subprocess.DEVNULL
        ).decode().strip()
        m = re.search(r"github\.com[:/](.+?)(?:\.git)?$", remote)
        if m:
            return m.group(1)
    except Exception:
        pass
    print("[ERROR] Не удалось определить репозиторий. Задайте GITHUB_REPOSITORY=owner/repo")
    sys.exit(1)

def get_branch() -> str:
    """Текущая ветка: из CI (GITHUB_REF_NAME) или локального git, иначе main."""
    ref = os.environ.get("GITHUB_REF_NAME", "").strip()
    if ref:
        return ref
    try:
        branch = subprocess.check_output(
            ["git", "rev-parse", "--abbrev-ref", "HEAD"], stderr=subprocess.DEVNULL
        ).decode().strip()
        if branch and branch != "HEAD":
            return branch
    except Exception:
        pass
    return "main"

# ── Зависимости от общих либ ─────────────────────────────────────────────────

# A bare function call with one string argument: `require_lib("urls")`,
# `LIB("catalog")`, `tryLib('fetch')`. Methods (`low:find("dood")`) and fields
# are not library loaders and stay out.
_CALL_WITH_STRING = re.compile(
    r'(?<![\w.:$])[A-Za-z_][A-Za-z0-9_]*\s*\(\s*["\']([a-z0-9_]+)["\']\s*\)'
)

def library_ids(root: Path) -> set[str]:
    return {f.stem for f in sorted((root / "libs").glob("**/*.lua"))}

def strip_comments(text: str) -> tuple[str, list[tuple[int, int]]]:
    """Комментарии — проза: `-- Loaded via require_lib("urls")` не зависимость.

    Комментарии заменяются пробелами той же длины, поэтому индексы в
    результате совпадают с исходником, а второй элемент — диапазоны строковых
    литералов: вызов, попавший ВНУТРЬ строки, — это текст, а не код.
    """
    out = list(text)
    spans: list[tuple[int, int]] = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if text.startswith("--", i):
            i += 2
            m = re.match(r"\[(=*)\[", text[i:])
            if m:
                close = "]" + m.group(1) + "]"
                end = text.find(close, i + len(m.group(0)))
                j = n if end < 0 else end + len(close)
            else:
                end = text.find("\n", i)
                j = n if end < 0 else end
            for k in range(i - 2, j):
                out[k] = " "
            i = j
        elif c in "\"'":
            j = i + 1
            while j < n and text[j] != c:
                if text[j] == "\\":
                    j += 1
                j += 1
            j = min(j + 1, n)
            spans.append((i, j))
            i = j
        elif c == "[":
            m = re.match(r"\[(=*)\[", text[i:])
            if m:
                close = "]" + m.group(1) + "]"
                end = text.find(close, i + len(m.group(0)))
                j = n if end < 0 else end + len(close)
                for k in range(i, j):
                    out[k] = " "
                i = j
            else:
                i += 1
        else:
            i += 1
    return "".join(out), spans

def scan_requires(text: str, lib_ids: set[str]) -> list[str]:
    """id либ, которые скрипт передаёт строкой в вызов функции (require_lib(id),
    LIB(id), локальные обёртки). Источник правды — код плагина, не ручной список."""
    code, spans = strip_comments(text)
    seen: list[str] = []
    for m in _CALL_WITH_STRING.finditer(code):
        # `local msg = "call require_lib('x') first"` is text, not a dependency.
        if any(start <= m.start() < end for start, end in spans):
            continue
        lib = m.group(1)
        if lib in lib_ids and lib not in seen:
            seen.append(lib)
    return seen

# ── Иконки ────────────────────────────────────────────────────────────────────

# Любая ссылка raw.githubusercontent.com/<owner>/<repo>/<ref>/… — репо и ветку
# в ней переписываем на текущую базу, иначе в форке/на ветке иконки ведут на
# чужой репозиторий или на удалённую ветку (404).
_RAW_URL = re.compile(r"https://raw\.githubusercontent\.com/[^/]+/[^/]+/(?:refs/heads/)?[^/\"]+")
_ICON_LINE = re.compile(r'^([ \t]*icon[ \t]*=[ \t]*")([^"]*)(")', re.MULTILINE)

def rebase_url(url: str, raw_base: str) -> str:
    if not url.startswith("https://raw.githubusercontent.com/"):
        return url
    return _RAW_URL.sub(raw_base, url)

def fix_plugin_icon(lua_file: Path, raw_base: str) -> bool:
    """Переписывает icon в самом .lua — индекс берёт иконку отсюда, и файл
    плагина должен с ним совпадать (иначе у установленных источников битая иконка)."""
    text = lua_file.read_text(encoding="utf-8-sig")
    new = _ICON_LINE.sub(
        lambda m: m.group(1) + rebase_url(m.group(2), raw_base) + m.group(3),
        text, count=1,
    )
    if new == text:
        return False
    lua_file.write_text(new, encoding="utf-8")
    return True

# ── Парсинг .lua ──────────────────────────────────────────────────────────────

def parse_lua(filepath: Path, lib_ids: set[str] = frozenset()) -> dict | None:
    try:
        text = filepath.read_text(encoding="utf-8-sig").replace("\r\n", "\n")
    except Exception as e:
        print(f"  [WARN] Не удалось прочитать {filepath.name}: {e}")
        return None

    def field(key):
        m = re.search(rf'^{key}\s*=\s*"([^"]+)"', text, re.MULTILINE)
        return m.group(1).strip() if m else None

    plugin_id = field("id")
    version   = field("version")
    if not plugin_id or not version:
        print(f"  [WARN] {filepath.name}: нет id или version — пропускаем")
        return None

    return {
        "id":           plugin_id,
        "name":         field("name") or plugin_id,
        "version":      version,
        "icon":         field("icon") or "",
        "status":       field("status"),  # None, если поля нет; "dead" если плагин мёртв
        "content_type": field("content_type"),
        "requires":     scan_requires(text, lib_ids),
    }

# ── Генерация index.yaml ──────────────────────────────────────────────────────

def extract_libraries(old_text: str) -> str:
    """Passthrough секции libraries: скрипт не знает источника правды для неё,
    поэтому вырезает блок из старого index.yaml и вставляет в новый."""
    m = re.search(r'^libraries:\n(?:[ \t]+.*\n?)*', old_text, re.MULTILINE)
    return m.group(0) if m else ""

def build_libraries(root: Path, raw_base: str) -> str:
    """Каталог общих либ libs/**/*.lua для корневого index.yaml, с sha256
    содержимого — приложение качает либу при расхождении хеша.
    id = basename (подпапки helpers/ hosters/ в URL отражаются, в id — нет)."""
    base = root / "libs"
    files = sorted(base.glob("**/*.lua"))
    if not files:
        return ""
    lines = ["libraries:"]
    for f in files:
        sha256 = hashlib.sha256(f.read_bytes()).hexdigest()
        rel = f.relative_to(base).as_posix()
        lines += [
            f'  - id: "{f.stem}"',
            f'    url: "{raw_base}/libs/{rel}"',
            f'    sha256: "{sha256}"',
        ]
    return "\n".join(lines) + "\n"

def build_lang_index(plugins: list[dict], lang_code: str, lang_name: str, libraries: str = "") -> str:
    lines = [
        f'language: "{lang_code}"',
        f'name: "{lang_name}"',
    ]
    if libraries:
        lines.append(libraries.rstrip("\n"))
    lines.append('sources:')
    for p in plugins:
        lines += [
            f'  - id: "{p["id"]}"',
            f'    name: "{p["name"]}"',
            f'    version: "{p["version"]}"',
            f'    url: "{p["url"]}"',
            f'    icon: "{p["icon"]}"',
            f'    language: "{lang_code}"',
        ]
        if p.get("content_type"):
            lines.append(f'    content_type: "{p["content_type"]}"')
        if p.get("requires"):
            lines.append("    requires: [" + ", ".join(f'"{r}"' for r in p["requires"]) + "]")
    return "\n".join(lines) + "\n"

def build_root_index(langs: list[dict], raw_base: str, libraries: str = "") -> str:
    """langs — список {"dir": str, "code": str, "name": str}"""
    lines = ["languages:"]
    for lang in langs:
        lines += [
            f'  {lang["dir"]}:',
            f'    name: "{lang["name"]}"',
            f'    url: "{raw_base}/{lang["dir"]}/index.yaml"',
        ]
    if libraries:
        lines.append(libraries.rstrip("\n"))
    return "\n".join(lines) + "\n"

def rewrite_readme(raw_base: str):
    """Подставляет в README.md актуальный Plugin Index URL (repo + ветка)."""
    readme = Path("README.md")
    if not readme.exists():
        return
    text = readme.read_text(encoding="utf-8")
    new_text = re.sub(
        r"(Plugin Index URL:[^\n]*?`)[^`]+(`)",
        lambda m: m.group(1) + raw_base + "/index.yaml" + m.group(2),
        text,
    )
    if new_text != text:
        readme.write_text(new_text, encoding="utf-8")
        print("  → README.md Plugin Index URL обновлён")

# ── Главная логика ────────────────────────────────────────────────────────────

def sync(root: Path):
    repo     = get_repo()
    branch   = get_branch()
    # SYNC_BASE_URL задаёт базу целиком — так генерится индекс для зеркала
    override = os.environ.get("SYNC_BASE_URL", "").strip()
    raw_base = override or RAW_BASE.format(repo=repo, branch=branch)
    print(f"Репозиторий : {repo}")
    print(f"Raw base    : {raw_base}\n")

    lib_ids = library_ids(root)
    lang_dirs = find_lang_dirs(root)
    if not lang_dirs:
        print("[WARN] Не найдено ни одной папки с .lua файлами.")
        return

    langs_meta = []  # для корневого индекса

    for lang_dir in lang_dirs:
        dir_path  = root / lang_dir
        lua_files = sorted(dir_path.glob("*.lua"))
        lang_code, lang_name = get_lang_meta(lang_dir, dir_path)

        print(f"── {lang_dir}/ ({len(lua_files)} плагинов) ──")

        plugins = []
        for lua_file in lua_files:
            meta = parse_lua(lua_file, lib_ids)
            if not meta:
                continue

            if fix_plugin_icon(lua_file, raw_base):
                print(f"  → {lua_file.name}: icon переписан на текущую базу")

            if meta["status"] == "dead":
                print(f"  [SKIP] {meta['id']} — status=dead, не включаем в индекс")
                continue

            icon = meta["icon"] or f"{raw_base}/icons/{meta['id']}.png"
            icon = rebase_url(icon, raw_base)
            plugins.append({
                "id":           meta["id"],
                "name":         meta["name"],
                "version":      meta["version"],
                "url":          f"{raw_base}/{lang_dir}/{lua_file.name}",
                "icon":         icon,
                "content_type": meta["content_type"],
                "requires":     meta["requires"],
            })
            print(f"  {meta['id']} v{meta['version']}")

        index_path = dir_path / "index.yaml"
        old_text   = index_path.read_text(encoding="utf-8") if index_path.exists() else ""
        libraries  = extract_libraries(old_text)
        new_text   = build_lang_index(plugins, lang_code, lang_name, libraries)

        if new_text != old_text:
            index_path.write_text(new_text, encoding="utf-8")
            print(f"  → {lang_dir}/index.yaml обновлён")
        else:
            print(f"  → без изменений")

        langs_meta.append({"dir": lang_dir, "code": lang_code, "name": lang_name})
        print()

    # Корневой index.yaml
    root_index = root / "index.yaml"
    new_root   = build_root_index(langs_meta, raw_base, build_libraries(root, raw_base))
    old_root   = root_index.read_text(encoding="utf-8") if root_index.exists() else ""

    print("── index.yaml (корневой) ──")
    if new_root != old_root:
        root_index.write_text(new_root, encoding="utf-8")
        print("  → обновлён")
    else:
        print("  → без изменений")

    rewrite_readme(raw_base)

if __name__ == "__main__":
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(".")
    sync(root.resolve())
