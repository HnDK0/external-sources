-- Hentasis — видео-плагин NoveLA (content_type = "video")
-- Сайт: https://hentasis1.top (DataLife Engine, русский хентай; 18+ без гейта:
-- на серверном HTML нет ни age-барьера, ни согласия — только DDoS-Guard cookie,
-- которая выдаётся на первый же ответ и не требуется для чтения).
-- Каталог: /  и /page/N/ (10 карточек .short-item, конец — /page/100/ отдаёт 404
-- с пустой сеткой; последняя страница — /page/99/, 9 карточек).
-- Поиск: POST на / (do=search&subaction=search&story=…&search_start=<страница>).
-- Счётчик в ответе: «найдено N ответов (Результаты запроса X - Y)»; hasNext =
-- Y < N — это совпало с собственной навигацией сайта на всех 9 страницах.
-- Страница тайтла: h1, og:image, meta description, .mov-lines (год/жанр/описание),
-- рейтинг — .unit-rating .current-rating (width:80% = 4.0 из 5).
-- Поток: собственный Playerjs, прямые mp4 с трёх CDN сайта
-- (svt05 / svt014 / zapt .hentasis1.top), файлы вида
-- "<Title>_01_02_03_rus_(www.Hentasis.top).mp4" + mp3 (хента-трек, не эпизод).
-- Отсюда модель: книга = страница тайтла, «серия» = один mp4-файл из плеера.
--
-- | Функция          | URL / селектор                              | Пример из ответа |
-- | getCatalogList   | /page/N/ → div.short-item                   | 10 карточек      |
-- | getCatalogSearch | POST / do=search&story=…&search_start=N      | 10 результатов   |
-- | getCatalogFiltered| /tags/<год>/ , /<раздел>/ (+ /page/N/)     | 10 карточек      |
-- | getBookTitle     | h1                                          | "Sister Breeder / …" |
-- | getBookCover     | meta[property="og:image"]                   | https://hentasis1.top/uploads/posts/…jpg |
-- | getBookDescr     | meta[name="description"]                    | 273 символа      |
-- | getBookGenres    | li с mov-label "Жанр:"                      | "Большие сиськи, Минет, …" |
-- | getBookRating    | .unit-rating .current-rating width          | width:80% → 4.0/5 |
-- | getBookLastUpdate| .short-date <span>DD</span><div>MM</div>YYYY | 29-10-2026 → 2026-10-29 |
-- | getChapterList   | new Playerjs({file:[{file:"…",title:"…"}]}) | 12 mp4 у /1034-sister-breeder.html |
-- | getVideoList     | тот же Playerjs, ?file=N                    | …/Sister-Breeder_01_rus_(www.Hentasis.top).mp4 |

content_type = "video"
id           = "hentasis"
name         = "Hentasis"
version      = "1.0.0"
baseUrl      = "https://hentasis1.top"
language     = "ru"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/hentasis.png"

-- ── GUARD: старые сборки без require_lib ──────────────────────────────
-- Top-level не должен падать (иначе плагин молча исчезает из списка
-- источников), поэтому либы грузятся через pcall, а ошибка поднимается из
-- публичных функций.
local libErr = nil
local HAS_LIBS = type(require_lib) == "function"

local function tryLib(libName)
    if not HAS_LIBS then return nil end
    local ok, res = pcall(require_lib, libName)
    if not ok then libErr = tostring(res) return nil end
    return res
end

local URLS    = tryLib("urls")
local FETCH   = tryLib("fetch")
local CATALOG = tryLib("catalog")
local SOURCES = tryLib("sources")
local HLS     = tryLib("hls")

local function ensureEngine()
    local missing = {}
    if not HAS_LIBS then missing[#missing + 1] = "require_lib" end
    if URLS == nil then missing[#missing + 1] = "urls" end
    if FETCH == nil then missing[#missing + 1] = "fetch" end
    if CATALOG == nil then missing[#missing + 1] = "catalog" end
    if SOURCES == nil then missing[#missing + 1] = "sources" end
    if HLS == nil then missing[#missing + 1] = "hls" end
    if #missing > 0 then
        show_error("Требуется обновление NoveLA",
            "Плагину нужны общие библиотеки (" .. table.concat(missing, ", ") ..
            "). Обновите приложение до последней версии." ..
            (libErr and (" " .. libErr) or ""))
        error("Требуется новая версия приложения: " .. table.concat(missing, ","), 0)
    end
end

local PAGE_TIMEOUT = 15000
local SEARCH_TIMEOUT = 20000

local function pageBody(url)
    return FETCH.page(url, { timeout = PAGE_TIMEOUT })
end

-- ── Каталог ───────────────────────────────────────────────────────────

-- Карточка каталога: div.short-item. Новости сайта (/news/) лежат в той же
-- сетке и выглядят так же, но видео у них нет — отсекаем по тегу в подвале.
local function isNewsCard(cardHtml)
    local bottom = html_select_first(cardHtml, "div.short-bottom")
    if not bottom then return false end
    local a = html_select_first(bottom.html, 'a[href*="/news/"]')
    return a ~= nil
end

local function catalogItems(body)
    local items = {}
    for _, card in ipairs(html_select(body, "div.short-item")) do
        local a = html_select_first(card.html, "a.short-link")
        local href = a and a:attr("href") or nil
        if type(href) == "string" and href ~= "" and not isNewsCard(card.html) then
            local title = a.text or ""
            local img = html_select_first(card.html, "div.short-img img")
            local cover
            if img then
                local src = img:attr("src") or img:attr("data-src")
                if type(src) == "string" and src ~= "" then cover = URLS.absUrl(baseUrl, src) end
            end
            items[#items + 1] = {
                title = string_clean(title),
                url   = URLS.absUrl(baseUrl, href),
                cover = cover,
            }
        end
    end
    return items
end

local function catalogUrl(index)
    index = tonumber(index) or 0
    if index <= 0 then return baseUrl .. "/" end
    return baseUrl .. "/page/" .. tostring(index + 1) .. "/"
end

function getCatalogList(index)
    ensureEngine()
    local body = pageBody(catalogUrl(index))
    if not body then return { items = {}, hasNext = false } end
    local items = catalogItems(body)
    -- /page/100/ отдаёт 404 с пустой сеткой, поэтому пустая страница = конец.
    return { items = items, hasNext = #items > 0 }
end

-- ── Поиск: DLE full search + live-search для коротких запросов ────────
-- search_start — номер страницы (1-based): 1 = первая, 2 = результаты 11-20.
local function searchItems(body)
    local items = {}
    for _, a in ipairs(html_select(body, "a.sres-wrap")) do
        local href = a:attr("href") or ""
        local h2 = html_select_first(a.html, "h2")
        local title = h2 and string_trim(h2.text) or ""
        if href ~= "" and title ~= "" then
            local img = html_select_first(a.html, "img")
            local cover
            if img then
                local src = img:attr("src")
                if type(src) == "string" and src ~= "" then cover = URLS.absUrl(baseUrl, src) end
            end
            items[#items + 1] = {
                title = string_clean(title),
                url   = URLS.absUrl(baseUrl, href),
                cover = cover,
            }
        end
    end
    return items
end

-- Полнотекстовый поиск сайта игнорирует слова короче 4 символов (замерено:
-- story=Моё → 0 результатов, story=тело → 10). Для таких запросов берём
-- live-search из шапки: POST /engine/ajax/controller.php?mod=search, который
-- отдаёт ссылки со span.searchheading. Он требует user_hash гостя со страницы.
-- UNVERIFIED: может вернуть новостную статью — тегов, отличающих её от тайтла,
-- в a.sres-wrap нет; на проверенных запросах таких не было.
local function liveSearch(query)
    local home = pageBody(baseUrl .. "/")
    local hash = home and home:match("dle_login_hash%s*=%s*'([%w]+)'")
    if not hash then return nil end
    local r = http_post(baseUrl .. "/engine/ajax/controller.php?mod=search",
        "query=" .. CATALOG.urlEncode(query) .. "&user_hash=" .. hash,
        { timeout = SEARCH_TIMEOUT })
    if not r.success then return nil end
    local items = {}
    for _, a in ipairs(html_select(r.body, "a[href]")) do
        local heading = html_select_first(a.html, "span.searchheading")
        local href = a:attr("href") or ""
        if heading and href ~= "" then
            local title = string_clean(heading.text)
            if title ~= "" then
                items[#items + 1] = { title = title, url = URLS.absUrl(baseUrl, href) }
            end
        end
    end
    return items
end

-- Следующая страница: счётчик сайта «найдено N ответов (Результаты X - Y)»,
-- конец диапазона Y < N. Замерено на «аниме» (найдено 50, страницы 1-5) и
-- «сезон» (6, одна страница) — на всех девяти страницах совпало с собственной
-- навигацией сайта. Именно счётчик, а не число карточек: /аниме/ с
-- search_start=6..9 отдаёт ещё 40 карточек (всего 89), но навигация сайта на
-- пятой странице заканчивается, поэтому по `#items > 0` было бы 4 лишние.
local function searchHasNext(body)
    local total = body:match("найдено%s*(%d+)%s*ответ")
    -- Два захвата: берём второй (конец диапазона), иначе сравнение идёт по X.
    local _, rangeTo = body:match("Результаты запроса%s*(%d+)%s*%-%s*(%d+)")
    if total and rangeTo then return tonumber(rangeTo) < tonumber(total) end
    -- Без счётчика — маркер сайта: <span class="pnext"><a>Вперед</a></span>.
    return body:find('<span class="pnext"><a', 1, true) ~= nil
end

function getCatalogSearch(index, query)
    ensureEngine()
    index = tonumber(index) or 0
    if type(query) ~= "string" or query == "" then
        return { items = {}, hasNext = false }
    end
    local body = "do=search&subaction=search&story=" .. CATALOG.urlEncode(query)
        .. "&search_start=" .. tostring(index + 1)
    local r = http_post(baseUrl .. "/", body, { timeout = SEARCH_TIMEOUT })
    if r.success then
        local items = searchItems(r.body)
        if #items > 0 or index > 0 then
            return { items = items, hasNext = searchHasNext(r.body) }
        end
    else
        log_error("Hentasis: поиск — HTTP " .. tostring(r.code))
    end
    -- Одна страница live-search, пагинации у него нет.
    local live = liveSearch(query)
    return { items = live or {}, hasNext = false }
end

-- ── Фильтры каталога ─────────────────────────────────────────────────
-- Таксономии сайта (они же ссылки в его меню) отдают обычную сетку
-- div.short-item + /page/N/:
--   /ozvuchka/   — Русская озвучка, 10 карточек, пагинация до /page/98/
--   /rus-sub/    — Субтитры, то же
--   /uncen/      — Без цензуры, 5 карточек на одной странице (/page/2/ → 404)
-- Теги: /tags/ — облако из /tags/<год>/, жанровых тегов там нет (замерено:
-- 64 ссылки, 33 уникальных, все года). Карточки и пагинация тега те же.
local SECTIONS = {
    { value = "ozvuchka", label = "Русская озвучка" },
    { value = "rus-sub",  label = "Субтитры" },
    { value = "uncen",    label = "Без цензуры" },
}

local SECTION_BY_VALUE = {}
for _, s in ipairs(SECTIONS) do SECTION_BY_VALUE[s.value] = true end

-- Список тегов со страницы /tags/ (годы по убыванию) или nil, если страница
-- не открылась — тогда остаётся фильтр разделов.
local function tagOptions()
    local body = pageBody(baseUrl .. "/tags/")
    if not body then return nil end
    local seen, options = {}, {}
    for _, a in ipairs(html_select(body, 'div.tags-page a[href*="/tags/"]')) do
        local slug = (a:attr("href") or ""):match("/tags/([^/]+)/?$")
        local label = a.text and string_clean(a.text) or ""
        -- Облако дублирует каждый год дважды — берём первый.
        if slug and label ~= "" and not seen[slug] then
            seen[slug] = true
            options[#options + 1] = { value = slug, label = label }
        end
    end
    table.sort(options, function(x, y)
        return (tonumber(y.value) or 0) < (tonumber(x.value) or 0)
    end)
    return #options > 0 and options or nil
end

function getFilterList()
    ensureEngine()
    local filters = {}
    local tags = tagOptions()
    if tags then
        local options = { { value = "", label = "Все теги" } }
        for _, o in ipairs(tags) do options[#options + 1] = o end
        filters[#filters + 1] = { type = "select", key = "tag",
            label = "Тег (год)", defaultValue = "", options = options }
    end
    local sections = { { value = "", label = "Все разделы" } }
    for _, s in ipairs(SECTIONS) do sections[#sections + 1] = s end
    filters[#filters + 1] = { type = "select", key = "section",
        label = "Раздел", defaultValue = "", options = sections }
    return filters
end

-- select приходит строкой, но движок/тестер могут прислать список.
local function filterValue(filters, key)
    local v = filters and filters[key]
    if type(v) == "table" then v = v[1] end
    return type(v) == "string" and v ~= "" and v or nil
end

-- Один сегмент за раз: /tags/<год>/ и /<раздел>/ — разные ветки каталога,
-- сайт не умеет их комбинировать. Приоритет у тега, раздел — если тега нет.
function getCatalogFiltered(index, filters)
    ensureEngine()
    index = tonumber(index) or 0
    local tag = filterValue(filters, "tag")
    local section = filterValue(filters, "section")
    local path
    if tag and not tag:find("[/%?#]") then
        path = "/tags/" .. CATALOG.urlEncode(tag) .. "/"
    elseif section and SECTION_BY_VALUE[section] then
        path = "/" .. section .. "/"
    end
    if not path then return getCatalogList(index) end

    local url = baseUrl .. path
    if index > 0 then url = url .. "page/" .. tostring(index + 1) .. "/" end
    local body = pageBody(url)
    if not body then return { items = {}, hasNext = false } end
    local items = catalogItems(body)
    return { items = items, hasNext = #items > 0 }
end


-- ── Метаданные тайтла ─────────────────────────────────────────────────

function getBookTitle(bookUrl)
    ensureEngine()
    local body = pageBody(bookUrl)
    if not body then return nil end
    local h1 = html_select_first(body, "h1")
    if not h1 then return nil end
    local title = string_clean(h1.text)
    return title ~= "" and title or nil
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local body = pageBody(bookUrl)
    if not body then return nil end
    local og = html_attr(body, 'meta[property="og:image"]', "content")
    if type(og) == "string" and og ~= "" then
        -- Часть страниц отдаёт og:image по http:// — на https-странице такая
        -- картинка блокируется, поэтому поднимаем схему.
        og = og:gsub("^http://", "https://")
        return URLS.absUrl(baseUrl, og)
    end
    return nil
end

function getBookDescription(bookUrl)
    ensureEngine()
    local body = pageBody(bookUrl)
    if not body then return nil end
    local desc = html_attr(body, 'meta[name="description"]', "content")
    if type(desc) ~= "string" then return nil end
    desc = string_trim(desc)
    return desc ~= "" and desc or nil
end

-- Строка списка .mov-lines: <li><div class="mov-label"><b>Жанр:</b></div> …</li>
local function movLine(body, label)
    for _, li in ipairs(html_select(body, "ul.mov-lines li")) do
        local lbl = html_select_first(li.html, "div.mov-label")
        if lbl and string_trim(lbl.text):find(label, 1, true) then
            local value = li.text or ""
            value = string_trim((value:gsub(string_trim(lbl.text), "", 1)))
            if value ~= "" then return value end
        end
    end
    return nil
end

function getBookGenres(bookUrl)
    ensureEngine()
    local body = pageBody(bookUrl)
    if not body then return {} end
    local raw = movLine(body, "Жанр:")
    if not raw then return {} end
    local genres, seen = {}, {}
    for _, g in ipairs(string_split(raw, ",")) do
        local name = string_trim(g)
        if name ~= "" and not seen[name] then
            seen[name] = true
            genres[#genres + 1] = name
        end
    end
    return genres
end

-- Шкала сайта — 5 звёзд в процентах: width:80% → "4.0/5".
function getBookRating(bookUrl)
    ensureEngine()
    local body = pageBody(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".unit-rating .current-rating")
    if not el then return nil end
    local pct = tonumber((el:attr("style") or ""):match("width:%s*(%d+)%%"))
    if not pct then return nil end
    return string.format("%.1f/5", pct / 20)
end

-- .short-date: <span>DD</span><div>MM</div>YYYY
-- UNVERIFIED: на ядре 0.3-local значение не доезжает в BookMeta (тестер печатает
-- nil даже при константном return) — селектор и формат сверены только по фикстуре.
function getBookLastUpdate(bookUrl)
    ensureEngine()
    local body = pageBody(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "div.short-date")
    if not el then return nil end
    local d, mo, y = (el.html or ""):match("<span>(%d+)</span><div>(%d+)</div>(%d%d%d%d)")
    if not d then return nil end
    return y .. "-" .. mo .. "-" .. d
end

-- ── Серии = mp4-файлы плеера ──────────────────────────────────────────

-- Playerjs-вызов: new Playerjs({id:"playerjs1",file:[{file:"…",title:"Файл 1"},…]})
-- Ключи без кавычек, поэтому вырезаем блок от "new Playerjs({" до "}]});".
local function playerFiles(body)
    local start = body:find("new Playerjs({", 1, true)
    if not start then return {} end
    local stop = body:find("}]});", start, true)
    if not stop then return {} end
    local block = body:sub(start, stop)
    local out = {}
    for u in block:gmatch('{file:"([^"]*)",title:"[^"]*"}') do
        out[#out + 1] = u
    end
    return out
end

-- Суффикс файла: "…_01_rus_(www…).mp4" → "rus"; "…_1_rus2_…" → "rus2";
-- у старых тайтлов суффикса нет ("…_1-2_(www…).mp4") → nil.
local function variantOf(url)
    local name = (url:match("([^/]+)$") or ""):lower()
    return name:match("_(rus%d*)_") or name:match("_(sub%d*)_")
end

-- Подпись файла: rus → "Озвучка", sub → "Субтитры", rus2 → "Озвучка 2";
-- при нескольких файлах одного варианта добавляется порядковый номер в нём.
local function fileLabel(variant, ordinal, total)
    if not variant then return nil end
    local kind, num = variant:match("^(%a+)(%d*)$")
    if not kind then return nil end
    local base = (kind == "rus") and "Озвучка" or "Субтитры"
    if num ~= "" then base = base .. " " .. tostring(tonumber(num) + 1) end
    if total > 1 then return base .. " " .. tostring(ordinal) end
    return base
end

-- mp4-файлы страницы в порядке плеера + количество файлов по вариантам.
local function videoFiles(body)
    local files, counts, n = {}, {}, 0
    for _, u in ipairs(playerFiles(body)) do
        if u ~= "" then
            n = n + 1
            -- mp3 рядом с mp4 — хента-трек (замерено: audio/mpeg), не эпизод.
            if u:find("%.mp4") then
                local v = variantOf(u) or "other"
                counts[v] = (counts[v] or 0) + 1
                files[#files + 1] = { url = u, index = n }
            end
        end
    end
    return files, counts
end

function getChapterList(bookUrl)
    ensureEngine()
    local body = pageBody(bookUrl)
    if not body then return {} end
    local files, counts = videoFiles(body)
    local chapters, ordinals = {}, {}
    for _, f in ipairs(files) do
        local variant = variantOf(f.url)
        local key = variant or "other"
        ordinals[key] = (ordinals[key] or 0) + 1
        local label = fileLabel(variant, ordinals[key], counts[key])
            or ("Файл " .. tostring(ordinals[key]))
        chapters[#chapters + 1] = {
            title = label,
            url   = bookUrl .. (bookUrl:find("?", 1, true) and "&" or "?")
                .. "file=" .. tostring(#chapters + 1),
        }
    end
    return chapters
end

-- ── Потоки ────────────────────────────────────────────────────────────

-- Мёртвые/неиграбельные хосты, проверенные замерами. Список пуст не случайно:
-- все три CDN плеера (svt05/svt014/zapt.hentasis1.top) 2026-12-08 отдают
-- 206 video/mp4 с Range и без Referer, а внешних iframe-хостеров на сайте нет
-- (проверено на 40 страницах тайтлов и на старых статьях). Пропуск до сети
-- всё равно нужен: он отсекает не-медиа файлы, которые в плеере лежат рядом.
-- UNVERIFIED: на текущей вёрстке пропуск не срабатывает (мёртвых хостов нет);
-- ветка реализована на случай, если сайт встроит сторонний embed.
local SKIP_HOSTS = {}

local function skipReason(url)
    local low = url:lower()
    for _, h in ipairs(SKIP_HOSTS) do
        if low:find(h.pattern) then return h.reason end
    end
    return nil
end

local function mediaExt(u)
    return HLS.hasMediaExt(u)
end

-- file=N из URL (его ставит getChapterList) — номер mp4-файла в плеере.
function getVideoList(episodeUrl)
    ensureEngine()
    local body = pageBody(episodeUrl)
    if not body then
        log_error("Hentasis: страница серии недоступна: " .. tostring(episodeUrl))
        return nil
    end
    local files = videoFiles(body)
    if #files == 0 then
        log_error("Hentasis: в плеере нет mp4: " .. tostring(episodeUrl))
        return nil
    end

    local want = tonumber(episodeUrl:match("[?&]file=(%d+)")) or 1
    local chosen = 1
    for i, f in ipairs(files) do
        f.variant = variantOf(f.url)
        if f.index == want then chosen = i end
    end
    local picked = files[chosen]
    -- Порядковый номер файла внутри его варианта — для подписи потока.
    local ordinal = 0
    for i = 1, chosen do
        if files[i].variant == picked.variant then ordinal = ordinal + 1 end
    end

    local reason = skipReason(picked.url)
    if reason then
        log_error("Hentasis: " .. picked.url .. " — пропущен: " .. reason)
        return nil
    end

    local url = picked.url
    if not mediaExt(url) then
        -- Не-медиа адрес (если сайт когда-нибудь встроит iframe-хостер):
        -- один батч на такой адрес, поток ищем в разметке страницы.
        local responses = http_get_batch({ url }, { timeout = PAGE_TIMEOUT })
        local r = responses[1]
        url = (type(r) == "table" and r.success) and HLS.pickStream(r.body, picked.url) or nil
        if not url then
            log_error("Hentasis: в плеере нет прямой ссылки: " .. picked.url)
            return nil
        end
    end

    local sources, seen = {}, {}
    SOURCES.push(sources, seen, {
        url     = url,
        quality = fileLabel(picked.variant, ordinal, 1) or ("Файл " .. tostring(picked.index)),
        headers = { ["Referer"] = episodeUrl },
        -- mime нужен только адресам без медиа-расширения (ветка, не and/or).
        mime    = (not mediaExt(url)) and "hls" or nil,
    })
    if #sources == 0 then return nil end
    return sources
end
