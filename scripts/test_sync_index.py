"""Regression tests for the dependency scan that produces index.yaml `requires`.

Run: python3 -m unittest discover -s scripts -p 'test_*.py'
"""

import re
import tempfile
import unittest
from pathlib import Path

import sync_index as s

ROOT = Path(__file__).resolve().parent.parent


class ScanRequiresTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lib_ids = s.library_ids(ROOT)

    def test_literal_loaders_are_dependencies(self):
        code = """
            local urls = require_lib("urls")
            local catalog = LIB('catalog')
            local meta = tryLib("meta")
        """
        self.assertEqual(["urls", "catalog", "meta"], s.scan_requires(code, self.lib_ids))

    def test_comments_are_not_dependencies(self):
        # The wording the corpus documents itself with.
        code = """
            -- Loaded via require_lib("otaku"); uses engine API
            --[[ require_lib('cdnlibs') ]]
            --[==[ LIB("readmanga") ]==]
            --- LIB("urls")
        """
        self.assertEqual([], s.scan_requires(code, self.lib_ids))

    def test_string_literals_are_not_dependencies(self):
        code = """
            local msg = "call require_lib('catalog') first"
            local other = 'LIB("urls") inside a string'
            local url = "https://example.com/a--b"
        """
        self.assertEqual([], s.scan_requires(code, self.lib_ids))

    def test_long_strings_are_not_dependencies(self):
        code = 'local doc = [==[ LIB("catalog") and require_lib("urls") ]==]'
        self.assertEqual([], s.scan_requires(code, self.lib_ids))

    def test_method_calls_are_not_dependencies(self):
        code = """
            if low:find("dood") then end
            local v = el:attr("content")
        """
        self.assertEqual([], s.scan_requires(code, self.lib_ids))

    def test_any_bare_call_with_a_library_id_is_a_dependency(self):
        # Conservative by design: a wrapper we have never seen is still caught,
        # at the cost of a dependency the plugin may not use. The failure mode
        # we refuse is the silent one (a lib required at runtime, undeclared).
        code = """
            local t = type("fetch")
            local ok = pcall(handler, "meta")
        """
        # A two-argument call (`pcall(handler, "meta")`) is not a loader form.
        self.assertEqual(["fetch"], s.scan_requires(code, self.lib_ids))

    def test_escaped_quote_does_not_swallow_following_code(self):
        code = 'local q = "say \\"hi\\""\nlocal u = require_lib("urls")'
        self.assertEqual(["urls"], s.scan_requires(code, self.lib_ids))

    def test_duplicates_are_collapsed_in_call_order(self):
        code = 'LIB("meta")\nLIB("urls")\nLIB("meta")'
        self.assertEqual(["meta", "urls"], s.scan_requires(code, self.lib_ids))


class ParsedDataTest(unittest.TestCase):
    """The committed indexes must only reference libraries that exist."""

    def test_every_requires_id_exists_in_libraries(self):
        lib_ids = s.library_ids(ROOT)
        self.assertTrue(lib_ids, "libs/ is empty")
        root = (ROOT / "index.yaml").read_text(encoding="utf-8")
        section = re.search(r"^libraries:\n((?:[ \t]+.*\n?)*)", root, re.MULTILINE)
        self.assertIsNotNone(section, "root index has no libraries section")
        declared = set(re.findall(r'^  - id: "([^"]+)"', section.group(1), re.MULTILINE))
        self.assertEqual(lib_ids, declared)

        for index in sorted(ROOT.glob("*/index.yaml")):
            text = index.read_text(encoding="utf-8")
            for raw in re.findall(r"^    requires: \[(.+)\]$", text, re.MULTILINE):
                for lib in re.findall(r'"([^"]+)"', raw):
                    self.assertIn(lib, lib_ids, f"{index.name}: unknown library '{lib}'")


class IconRewriteTest(unittest.TestCase):
    """icon в .lua должен вести на текущую базу: старая ветка отдаёт 404."""

    BASE = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)

    def _plugin(self, icon_line):
        p = self.dir / "x.lua"
        p.write_text(f'id = "x"\nversion = "1.0.0"\n{icon_line}\n', encoding="utf-8")
        return p

    def test_old_branch_icon_is_rebased_in_the_plugin_file(self):
        p = self._plugin('icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/main/icons/x.png"')
        self.assertTrue(s.fix_plugin_icon(p, self.BASE))
        self.assertIn(f'icon     = "{self.BASE}/icons/x.png"', p.read_text(encoding="utf-8"))

    def test_refs_heads_form_is_rebased_too(self):
        p = self._plugin('icon = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/main/icons/x.png"')
        self.assertTrue(s.fix_plugin_icon(p, self.BASE))
        self.assertIn(f'icon = "{self.BASE}/icons/x.png"', p.read_text(encoding="utf-8"))

    def test_already_correct_icon_is_left_untouched(self):
        p = self._plugin(f'icon = "{self.BASE}/icons/x.png"')
        self.assertFalse(s.fix_plugin_icon(p, self.BASE))

    def test_non_raw_icon_is_left_untouched(self):
        p = self._plugin('icon = "https://example.com/icons/x.png"')
        self.assertFalse(s.fix_plugin_icon(p, self.BASE))
        self.assertIn("https://example.com/icons/x.png", p.read_text(encoding="utf-8"))


class HosterAutoTest(unittest.TestCase):
    """M.autoHosts / M.auto validation and the generated HOST_HINTS block."""

    AUTO_BODY = (
        "M.auto = {\n"
        "    finish = function(body, entry, opts) return {} end,\n"
        "}\n"
    )

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.hosters = self.root / "libs" / "hosters"
        self.helpers = self.root / "libs" / "helpers"
        self.hosters.mkdir(parents=True)
        self.helpers.mkdir(parents=True)

    def _lib(self, name, hosts='{ "dood" }', auto=None, base=None):
        text = (
            "local M = {}\n"
            f"M.autoHosts = {hosts}\n"
            f"{self.AUTO_BODY if auto is None else auto}"
            "return M\n"
        )
        path = (base or self.hosters) / f"{name}.lua"
        path.write_text(text, encoding="utf-8")
        return path

    def _autoresolve(self, block=None):
        text = "-- header\n"
        if block is not None:
            text += block + "\n"
        text += "return {}\n"
        (self.hosters / "autoresolve.lua").write_text(text, encoding="utf-8")

    def test_valid_libs_pass_and_service_libs_are_excluded(self):
        for name in ("autoresolve", "autoregistry", "embeds", "mirrors"):
            (self.hosters / f"{name}.lua").write_text("return {}\n", encoding="utf-8")
        self._lib("dood")
        self._lib("voe", hosts='{ "voe.sx" }')
        self.assertEqual([], s.check_hoster_coverage(self.root))
        entries, _ = s.scan_hoster_autos(self.root)
        self.assertEqual(
            [{"id": "dood", "hints": ["dood"]},
             {"id": "voe", "hints": ["voe.sx"]}],
            entries,
        )

    def test_missing_auto_hosts_is_reported(self):
        (self.hosters / "dood.lua").write_text(
            'local M = {}\n' + self.AUTO_BODY + "return M\n", encoding="utf-8")
        errors = s.check_hoster_coverage(self.root)
        self.assertEqual(1, len(errors))
        self.assertIn("dood.lua", errors[0])
        self.assertIn("M.autoHosts", errors[0])

    def test_empty_auto_hosts_is_reported(self):
        self._lib("dood", hosts="{}")
        errors = s.check_hoster_coverage(self.root)
        self.assertEqual(1, len(errors))
        self.assertIn("empty", errors[0])

    def test_uppercase_hint_is_reported(self):
        self._lib("dood", hosts='{ "Dood" }')
        errors = s.check_hoster_coverage(self.root)
        self.assertEqual(1, len(errors))
        self.assertIn("lowercase", errors[0])

    def test_non_string_hint_is_reported(self):
        self._lib("dood", hosts="{ 123 }")
        errors = s.check_hoster_coverage(self.root)
        self.assertEqual(1, len(errors))
        self.assertIn("string literals", errors[0])

    def test_missing_auto_table_is_reported(self):
        self._lib("dood", auto="")
        errors = s.check_hoster_coverage(self.root)
        self.assertEqual(1, len(errors))
        self.assertIn("M.auto", errors[0])

    def test_missing_finish_is_reported(self):
        self._lib("dood", auto="M.auto = {\n    plan = function() end,\n}\n")
        errors = s.check_hoster_coverage(self.root)
        self.assertEqual(1, len(errors))
        self.assertIn("finish", errors[0])

    def test_mega_helper_is_required(self):
        self._lib("dood")
        (self.helpers / "mega.lua").write_text("return {}\n", encoding="utf-8")
        errors = s.check_hoster_coverage(self.root)
        self.assertTrue(errors)
        self.assertTrue(all("helpers/mega.lua" in e for e in errors))

        self._lib("mega", hosts='{ "mega.nz" }', base=self.helpers)
        self.assertEqual([], s.check_hoster_coverage(self.root))
        entries, _ = s.scan_hoster_autos(self.root)
        self.assertEqual(
            [{"id": "dood", "hints": ["dood"]},
             {"id": "mega", "hints": ["mega.nz"]}],
            entries,
        )

    def test_entries_are_sorted_with_declared_hint_order(self):
        self._lib("voe", hosts='{ "voe", "voe.sx" }')
        self._lib("dood", hosts='{ "dood" }')
        entries, errors = s.scan_hoster_autos(self.root)
        self.assertEqual([], errors)
        self.assertEqual(["dood", "voe"], [e["id"] for e in entries])
        self.assertEqual(["voe", "voe.sx"], entries[1]["hints"])

    def test_block_formatting_and_idempotence(self):
        self._autoresolve(
            "-- BEGIN AUTO HOSTS (generated by scripts/sync_index.py)\n"
            "local HOST_HINTS = {}\n"
            "-- END AUTO HOSTS"
        )
        self._lib("voe", hosts='{ "voe", "voe.sx" }')
        self._lib("dood")
        entries, errors = s.scan_hoster_autos(self.root)
        self.assertEqual([], errors)

        self.assertTrue(s.update_auto_hosts_block(self.root, entries))
        expected = (
            "-- BEGIN AUTO HOSTS (generated by scripts/sync_index.py)\n"
            "local HOST_HINTS = {\n"
            '    { id = "dood", hints = { "dood" } },\n'
            '    { id = "voe", hints = { "voe", "voe.sx" } },\n'
            "}\n"
            "-- END AUTO HOSTS"
        )
        text = (self.hosters / "autoresolve.lua").read_text(encoding="utf-8")
        self.assertEqual(f"-- header\n{expected}\nreturn {{}}\n", text)
        self.assertFalse(s.update_auto_hosts_block(self.root, entries))
        self.assertEqual(
            text, (self.hosters / "autoresolve.lua").read_text(encoding="utf-8"))

    def test_empty_registry_block(self):
        block = s.build_auto_hosts_block([])
        self.assertEqual(
            "-- BEGIN AUTO HOSTS (generated by scripts/sync_index.py)\n"
            "local HOST_HINTS = {}\n"
            "-- END AUTO HOSTS",
            block,
        )

    def test_strings_are_escaped(self):
        block = s.build_auto_hosts_block(
            [{"id": "x", "hints": ['a"b', "c\\d"]}])
        self.assertIn('hints = { "a\\"b", "c\\\\d" }', block)

    def test_missing_markers_fail(self):
        self._autoresolve("local HOST_HINTS = {}\n")
        with self.assertRaises(SystemExit):
            s.update_auto_hosts_block(self.root, [])

    def test_duplicate_markers_fail(self):
        self._autoresolve(
            "-- BEGIN AUTO HOSTS (generated by scripts/sync_index.py)\n"
            "local HOST_HINTS = {}\n"
            "-- END AUTO HOSTS\n"
            "-- BEGIN AUTO HOSTS (generated by scripts/sync_index.py)\n"
            "-- END AUTO HOSTS"
        )
        with self.assertRaises(SystemExit):
            s.update_auto_hosts_block(self.root, [])

    def test_repo_hoster_coverage_is_complete(self):
        # Fails while the hoster libs are still being migrated to M.auto.
        self.assertEqual([], s.check_hoster_coverage(ROOT))


if __name__ == "__main__":
    unittest.main()
