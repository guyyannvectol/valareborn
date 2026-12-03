from importlib.machinery import SourceFileLoader
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest

EDITOR = Path(__file__).resolve().parents[1]
TOOLS = EDITOR.parents[1] / "tools"
sys.path[:0] = [str(TOOLS), str(EDITOR)]

from page_bridge import analyze, page_diagnostics, project_sources, utf16, vala_options
from pages import generate_page

loader = importlib.util.spec_from_file_location(
    "starter", TOOLS / "valareborn",
    loader=SourceFileLoader("starter", str(TOOLS / "valareborn")),
)
starter = importlib.util.module_from_spec(loader)
loader.loader.exec_module(starter)


class PageTests(unittest.TestCase):
    def assert_diagnostic(self, source, needle, message, options=()):
        (diagnostic,) = analyze(source, options)["diagnostics"]
        start = source.index(needle)
        self.assertEqual(diagnostic["start"], utf16(source[:start]))
        self.assertEqual(diagnostic["end"], utf16(source[:start + len(needle)]))
        self.assertIn(message, diagnostic["message"])

    def test_directives(self):
        prefix = '@component Exemple\n@page "/"\n@title "É😀"\n'
        for directive, needle, message in (
            ("@rendermode  invalide  ", "invalide", "mode de rendu inconnu"),
            ("@prerender peut-être", "peut-être", "true ou false"),
            ("@inconnue oui", "@inconnue oui", "inconnue ou dupliquée"),
            ('@title "Double"', '@title "Double"', "inconnue ou dupliquée"),
            ("@factory true", "@factory true", "inconnue ou dupliquée"),
        ):
            with self.subTest(directive=directive):
                self.assert_diagnostic(prefix + directive + "\n", needle, message)
        self.assert_diagnostic('@component Exemple\n@page "sans barre"\n',
                               '"sans barre"', 'utilisez @page')
        self.assert_diagnostic('@component Exemple\n@title "Sans route"\n',
                               '"Sans route"', "configurent une route")
        self.assert_diagnostic("@component Exemple\n@factory\n", "@factory", "avec une route @page")
        self.assert_diagnostic("@component invalide\n", "invalide", "nom de classe Vala")

    def test_interpolation_and_code_delimiters(self):
        prefix = "@component Exemple\n\n<p>É😀 {{ ok }}</p>\n<p>😀 "
        self.assert_diagnostic(prefix + "{{ \n }}", "{{ \n }}", "vide")
        self.assert_diagnostic("@component Exemple\n\n<p>😀 {{ autre", "{{", "non fermée")
        self.assert_diagnostic("@component Exemple\n\n@code {\n  int x;\n",
                               "@code", "sa propre ligne")

    def test_projection_preserves_interpolations_and_code(self):
        source = '@component Exemple\n\n<p>😀{{ "é😀" +\n autre }}{{ nom }}</p>\n@code {\n    int x;\n}\n'
        result = analyze(source, [])
        self.assertEqual(result["diagnostics"], [])
        self.assertEqual(len(result["mappings"]), 3)
        original = source.encode("utf-16-le")
        generated = result["generated"].encode("utf-16-le")
        for start, projection, size in result["mappings"]:
            self.assertEqual(original[start * 2:(start + size) * 2],
                             generated[projection * 2:(projection + size) * 2])

    def test_interpolation_recovery_and_literals(self):
        source = (
            '@component Exemple\n\n<p>{{ count.ab</p>\n'
            '<p>{{ "}}" + count.to_string () }}</p>\n'
            '<p>{{ count /* }} */ }}</p>\n'
        )
        result = analyze(source, [])
        self.assertIn("non fermée", result["diagnostics"][0]["message"])
        self.assertEqual(
            [source[start:start + size] for start, _, size in result["mappings"]],
            [" count.ab", ' "}}" + count.to_string () ', " count /* }} */ "],
        )
        self.assertEqual(analyze(source.replace("{{ count.ab", ""), [])["diagnostics"], [])

    def test_code_after_header_without_markup(self):
        source = "@component\tExemple\n@code {\n    public int x = 1;\n}\n"
        result = analyze(source, vala_options())
        self.assertEqual([item for item in result["diagnostics"] if item["severity"] == "error"], [])
        self.assertEqual(len(result["mappings"]), 1)

    def test_generated_starter(self):
        for name, source in starter.STARTER.items():
            if name.endswith(".vr"):
                with self.subTest(page=name):
                    self.assertEqual(analyze(source, vala_options())["diagnostics"], [])

    def test_event_attributes(self):
        source = """@component Exemple

<!-- <button @onclick="commentaire"> -->
<script>const text = '<button @onclick="texte">';</script>
<button title="{{ title ("<button @onclick='ignore'>") }}" @onclick='incrementer'>+</button>
<form
    @onsubmit="enregistrer"><input name="vr-payload"></form>
@code {
    private string title (string text) { return text; }
    private void incrementer () {}
    private void enregistrer (string value) {}
}
"""
        generated, mappings = generate_page(source, "page.vr")
        for event_id, handler, argument in ((1, "incrementer", ""), (2, "enregistrer", "payload")):
            self.assertIn(f'data-vr-event=\\"{event_id}\\"', generated)
            self.assertIn(f"this.{handler} ({argument});", generated)
            self.assertIn(handler, [source[start:start + size] for start, _, size in mappings])
        self.assertIn('@onclick=\\"commentaire\\"', generated)
        self.assertIn('@onclick=\\"texte\\"', generated)
        self.assertEqual(analyze(source, vala_options())["diagnostics"], [])

    def test_invalid_event_attributes(self):
        prefix = "@component Exemple\n\n"
        for markup, needle, message in (
            ('<button @onclick="incrementer ()">+</button>', '@onclick="incrementer ()"', "nom de méthode"),
            ('<button @onclick=incrementer>+</button>', '@onclick=incrementer', "guillemets"),
            ('<div @onclick="incrementer"></div>', '@onclick="incrementer"', "sur <button>"),
            ('<button @onclick="incrementer" @onclick="autre">+</button>', '@onclick="incrementer"', "dupliqué"),
            ('<button @onclick="incrementer" data-vr-event="1">+</button>', 'data-vr-event="1"', "ou data-vr-event"),
        ):
            with self.subTest(markup=markup):
                self.assert_diagnostic(prefix + markup, needle, message)

    def test_list_template_and_payload_dispatch(self):
        source = (EDITOR.parents[1] / "examples" / "declarative_list.vr").read_text(encoding="utf-8")
        generated, mappings = generate_page(source, "page.vr")
        self.assertIn("foreach (var item in this.items) {", generated)
        self.assertIn("return this.add_item (payload);", generated)
        self.assertIn("return this.remove_item (payload);", generated)
        self.assertEqual(analyze(source, vala_options())["diagnostics"], [])
        self.assertIn("item.id", [source[start:start + size] for start, _, size in mappings])

    def test_list_template_diagnostics_and_recovery(self):
        source = "@component Exemple\n@state items v1\n@foreach item in items\n<li>{{ item.text }}</li>\n"
        self.assert_diagnostic(source, "@foreach item in items", "@foreach non fermé")
        self.assert_diagnostic(source.replace("in items", "in absent"), "@foreach item in absent", "@state")
        self.assert_diagnostic(source.replace("items v1", "items"), "items", "une version")
        partial = source.replace("items v1", "items").replace("in items", "in").replace("text }}", "te")
        result = analyze(partial, [])
        self.assertIn("foreach (var item in this.items) {", result["generated"])
        self.assertIn(" item.te", [partial[start:start + size] for start, _, size in result["mappings"]])
        literal = """@component Exemple
@state items v1
<!--
@foreach ignored in items
-->
<textarea>
@foreach ignored in items
</textarea>
"""
        output, _ = generate_page(literal, "page.vr")
        self.assertNotIn("foreach (", output)

    @unittest.skipUnless(vala_options(), "requires installed ValaReborn VAPI")
    def test_project_diagnostics(self):
        source = '@component Exemple\n\n<p>{{ helper (new Companion ()) + absent }}</p>\n'
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "helper.vala").write_text(
                'string helper (Companion companion) { return ""; }\n', encoding="utf-8")
            (root / "companion.vr").write_text("@component Companion\n\n<p>Companion</p>\n", encoding="utf-8")
            (root / "active.vr").write_text(source, encoding="utf-8")
            sources = project_sources(root, root / "active.vr",
                                      ["active.vr", "helper.vala", "missing.vala", "companion.vr", "./helper.vala"])
            self.assertEqual(sources, [root / "helper.vala", root / "companion.vr"])
            (problem,) = page_diagnostics(source, vala_options(), sources)
            self.assertIn("absent", problem["message"])
            self.assertEqual(problem["start"], source.index("absent"))

    @unittest.skipUnless(vala_options(), "requires installed ValaReborn VAPI")
    def test_valac_on_original_ranges(self):
        options = vala_options()
        self.assert_diagnostic('@component Exemple\n\n<p>😀{{ "é😀" +\n inconnu }}</p>\n',
                               "inconnu", "does not exist", options)
        self.assert_diagnostic(
            '@component Exemple\n\n@code {\n    string f () { return "é😀" + absent; }\n}\n',
            "absent", "does not exist", options,
        )
        self.assert_diagnostic(
            '@component Exemple\n\n<button title="é😀" @onclick="absent">+</button>\n',
            "absent", "does not exist", options,
        )


if __name__ == "__main__":
    unittest.main()
