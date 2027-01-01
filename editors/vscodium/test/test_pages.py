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

    def test_conditional_general_foreach_and_bind(self):
        source = """@component ContactPage

@if loading
<p>Chargement…</p>
@else
<form @onsubmit="save">
  <input type="text" @bind:input="title" @bind:after="check_title">
  <input type="checkbox" @bind="urgent">
  <select @bind="priority"><option value="normal">Normal</option></select>
  <textarea @bind="note"></textarea>
</form>
<ul>
@foreach tag in tags
  <li>{{ tag }}</li>
@endforeach
</ul>
@endif

@code {
    private bool loading;
    private string title = "";
    private bool urgent;
    private string priority = "normal";
    private string note = "";
    private string[] tags = {};
    private void check_title () {}
    private void save (string _) {}
}
"""
        generated, mappings = generate_page(source, "page.vr")
        self.assertIn("if ((loading)) {", generated)
        self.assertIn("} else {", generated)
        self.assertIn("foreach (var tag in tags) {", generated)
        self.assertIn('data-vr-bind=\\"input\\"', generated)
        self.assertIn('data-vr-bind=\\"change\\"', generated)
        self.assertIn('data-vr-value=\\""', generated)
        self.assertIn("this.title = payload;", generated)
        self.assertIn("this.check_title ();", generated)
        self.assertIn('this.urgent = payload == "1";', generated)
        mapped = [source[start:start + size] for start, _, size in mappings]
        for symbol in ("loading", "title", "check_title", "urgent", "priority", "note", "tags", "tag", "save"):
            self.assertIn(symbol, mapped)
        self.assertEqual(analyze(source, vala_options())["diagnostics"], [])

    def test_conditional_and_bind_diagnostics_and_completion_recovery(self):
        prefix = "@component Exemple\n\n"
        for body, needle, message in (
            ("@if ok\n<p>Oui</p>\n", "@if ok", "@if non fermé"),
            ("@else\n", "@else", "@else sans @if"),
            ("@endif\n", "@endif", "@endif sans @if"),
            ("@if ok\n@else\n  @else\n@endif\n", "  @else", "@else sans @if"),
            ("@if\n<p>Vide</p>\n@endif\n", "@if", "@if condition"),
            ('<div @bind="x"></div>', '@bind="x"', "sur <input>, <textarea> ou <select>"),
            ('<input @bind="x" @bind:input="y">', '@bind="x"', "@bind est dupliqué"),
            ('<input @bind:after="check">', '@bind:after="check"', "@bind:after exige"),
            ('<input @bind="x" value="a">', 'value="a"', "gère déjà l’attribut value"),
            ('<input type="checkbox" @bind="x" checked>', "checked", "gère déjà l’attribut checked"),
            ('<textarea @bind="x">texte</textarea>', '@bind="x"', "doit être vide"),
            ('<input @bind="x" data-vr-bind="change">', 'data-vr-bind="change"', "ou data-vr-event"),
        ):
            with self.subTest(body=body):
                self.assert_diagnostic(prefix + body, needle, message)

        # @if immediately following header directives must start markup, not the header.
        immediate_if = (
            "@component ImmediateIf\n"
            "@if visible\n"
            "<p>OK</p>\n"
            "@endif\n"
            "@code {\n    private bool visible;\n}\n"
        )
        immediate_result = analyze(immediate_if, vala_options())
        self.assertEqual(immediate_result["diagnostics"], [])
        self.assertIn("if ((visible)) {", immediate_result["generated"])

        # Completion recovery during incomplete typing of @if, @foreach and @bind.
        partial = (
            "@component Exemple\n\n"
            "@if load\n"
            '<input @bind="tit" @bind:after="val">\n'
            "@foreach item in it\n"
            "<p>{{ item }}</p>\n"
        )
        result = analyze(partial, [])
        self.assertIn("if ((load)) {", result["generated"])
        self.assertIn("foreach (var item in it) {", result["generated"])
        self.assertIn("this.tit = payload;", result["generated"])
        self.assertIn("this.val ();", result["generated"])

    def test_wasm_string_bind_and_strict_diagnostics(self):
        source = """@component WasmNote
@page "/wasm-note/"
@rendermode InteractiveWebAssembly

<form @onsubmit="save">
  <input type="text" @bind:input="note" @bind:after="touch">
  <input type="checkbox" @bind="done">
  <select @bind="priority"><option value="normal">Normal</option></select>
  <textarea @bind:input="memo"></textarea>
</form>
@if count > 0 && count < limit
<p>En progression</p>
@endif
@if count == 0 || priority == "express"
<p>Initial ou express</p>
@endif
@if priority != "brouillon"
<p>Actif</p>
@endif
@if note != ""
<p>{{ note }}</p>
@endif
<output>{{ count.to_string () }}</output>

@code {
    private int count = 0;
    private int limit = 5;
    private bool done = false;
    private string note = "";
    private string priority = "normal";
    private string memo = "";

    private void touch () { count++; }
    private void save (string payload) { note = payload; }
}
"""
        generated, mappings = generate_page(source, "wasm_note.vr")
        self.assertIn('if ((note != "")) {', generated)
        self.assertIn('if ((count > 0 && count < limit)) {', generated)
        self.assertIn('if ((count == 0 || priority == "express")) {', generated)
        self.assertIn("this.note = payload;", generated)
        self.assertIn("this.priority = payload;", generated)
        self.assertIn("this.memo = payload;", generated)
        self.assertIn("this.touch ();", generated)
        self.assertEqual(analyze(source, vala_options())["diagnostics"], [])

        # Strict Wasm diagnostics when build_browser=True
        from pages import PageError, scalar_condition
        fields = {"count": "int", "limit": "int", "done": "bool", "note": "string", "priority": "string"}
        numeric = source.replace('@bind:input="note"', '@bind:input="limit"')
        self.assertEqual(analyze(numeric, vala_options())["diagnostics"], [])
        self.assertIn("this.limit.to_string ()", generate_page(numeric, "numeric.vr")[0])
        self.assertEqual(scalar_condition('(done || (count > 0 && done)) && count < limit', fields, 0),
                         'if ((this.done || (this.count > 0 && this.done)) && this.count < this.limit) {')
        for invalid in ("()", "(done", "done)", "(done || done && done)", "done && ()"):
            with self.assertRaises(PageError):
                scalar_condition(invalid, fields, 0)
        self.assertEqual(
            scalar_condition('priority == "express" || done', fields, 0),
            'if (this.priority == "express" || this.done) {',
        )
        self.assertEqual(
            scalar_condition('count > 0 && count < limit && !done', fields, 0),
            'if (this.count > 0 && this.count < this.limit && !this.done) {',
        )
        self.assertEqual(
            scalar_condition('note == "a && b" || priority != "brouillon"', fields, 0),
            'if (this.note == "a && b" || this.priority != "brouillon") {',
        )
        self.assertEqual(
            scalar_condition('items.length < limit && edits >= items.length',
                             {"edits": "int", "limit": "int"}, 0, state_field="items"),
            'if (this.items.length < this.limit && this.edits >= this.items.length) {',
        )
        with self.assertRaises(PageError) as mixed_ops:
            scalar_condition('priority == "express" || done && count > 0', fields, 0)
        self.assertIn("ne mélangez pas && et ||", str(mixed_ops.exception))
        with self.assertRaises(PageError) as escaped_lit:
            scalar_condition(r'priority == "a\nb"', fields, 0)
        self.assertIn("comparaison de texte", str(escaped_lit.exception))
        with self.assertRaises(PageError) as trailing_op:
            scalar_condition('count > 0 &&', fields, 0)
        self.assertIn("opérande autour de &&", str(trailing_op.exception))
        with self.assertRaises(PageError) as wrong_bind:
            generate_page(source.replace('@bind:input="note"', '@bind:input="done"'), "wasm_note.vr", build_browser=True)
        self.assertIn("attend un champ string", str(wrong_bind.exception))
        with self.assertRaises(PageError) as wrong_select:
            generate_page(source.replace('@bind="priority"', '@bind="count"'), "wasm_note.vr", build_browser=True)
        self.assertIn("attend un champ string", str(wrong_select.exception))
        with self.assertRaises(PageError) as wrong_textarea:
            generate_page(source.replace('@bind:input="memo"', '@bind:input="done"'), "wasm_note.vr", build_browser=True)
        self.assertIn("attend un champ string", str(wrong_textarea.exception))
        with self.assertRaises(PageError) as wrong_check:
            generate_page(source.replace('@bind="done"', '@bind="note"'), "wasm_note.vr", build_browser=True)
        self.assertIn("attend un champ bool", str(wrong_check.exception))
        with self.assertRaises(PageError) as wrong_if:
            generate_page(source.replace('@if count > 0 && count < limit', '@if note > 0'), "wasm_note.vr", build_browser=True)
        self.assertIn("comparaison entière", str(wrong_if.exception))
        with self.assertRaises(PageError) as wrong_if_expr:
            generate_page(source.replace('@if count > 0 && count < limit', '@if count + 1 > 0'), "wasm_note.vr", build_browser=True)
        self.assertIn("comparaison entière", str(wrong_if_expr.exception))
        with self.assertRaises(PageError) as mixed_if_page:
            generate_page(source.replace('@if count == 0 || priority == "express"', '@if count == 0 || priority == "express" && done'),
                          "wasm_note.vr", build_browser=True)
        self.assertIn("ne mélangez pas && et ||", str(mixed_if_page.exception))

        # Completion recovery during incomplete typing in a Wasm page with string + @bind:input + enriched @if
        partial = source.replace("{{ note }}", "{{ no").replace('@if count > 0 && count < limit', '@if priority == "express" && ')
        result = analyze(partial, [])
        self.assertIn("this.note = payload;", result["generated"])
        self.assertIn(" no", [partial[start:start + size] for start, _, size in result["mappings"]])

    def test_wasm_state_with_scalars_and_strict_diagnostics(self):
        source = """@component FilteredWasm
@page "/filtered-wasm/"
@rendermode InteractiveAuto
@state items v1

<form @onsubmit="add_item"><input name="vr-payload"></form>
<input type="text" @bind:input="filter" @bind:after="bump">
<input type="checkbox" @bind="only_long">
<output>{{ edits.to_string () }} / {{ items.length.to_string () }}</output>
<ul>
@foreach item in items
  @if matches (item.text)
  <li>{{ item.text }}</li>
  @endif
@endforeach
</ul>

@code {
    private int edits = 0;
    private bool only_long = false;
    private string filter = "";

    private void bump () { edits++; }
    private bool matches (string text) { return filter == "" || text == filter; }
    private bool add_item (string text) {
        items += VrListItem () { id = "0", text = text };
        return true;
    }
}
"""
        generated, mappings = generate_page(source, "filtered_wasm.vr")
        self.assertIn("foreach (var item in this.items) {", generated)
        self.assertIn("this.filter = payload;", generated)
        self.assertIn("this.bump ();", generated)
        self.assertIn('this.only_long = payload == "1";', generated)
        self.assertEqual(analyze(source, vala_options())["diagnostics"], [])

        # Strict diagnostics: binding @state collection, wrong field type, unsupported @if, non-portable field.
        from pages import PageError
        self.assert_diagnostic(
            source.replace('@bind:input="filter"', '@bind:input="items"'),
            '@bind:input="items"',
            "collection @state items",
        )
        with self.assertRaises(PageError) as wrong_bind:
            generate_page(source.replace('@bind:input="filter"', '@bind:input="only_long"'),
                          "filtered_wasm.vr", build_browser=True)
        self.assertIn("attend un champ string", str(wrong_bind.exception))
        with self.assertRaises(PageError) as wrong_if:
            generate_page(source.replace("@if matches (item.text)", "@if edits + 1 > items.length"),
                          "filtered_wasm.vr", build_browser=True)
        self.assertIn("comparaison entière", str(wrong_if.exception))
        with self.assertRaises(PageError) as bad_field:
            generate_page(source.replace("private int edits = 0;", "private double ratio = 1.0;"),
                          "filtered_wasm.vr", build_browser=True)
        self.assertIn("champs int, bool ou string", str(bad_field.exception))

        # Completion recovery during incomplete typing with @state + scalar fields.
        partial = source.replace("{{ item.text }}", "{{ item.te").replace('@bind:input="filter"', '@bind:input="fil"')
        result = analyze(partial, [])
        self.assertIn("foreach (var item in this.items) {", result["generated"])
        self.assertIn("this.fil = payload;", result["generated"])
        self.assertIn(" item.te", [partial[start:start + size] for start, _, size in result["mappings"]])

    @unittest.skipUnless(vala_options(), "requires installed ValaReborn VAPI")
    def test_project_diagnostics(self):
        source = '@component Exemple\n\n<p>{{ helper (new Companion ()) + absent }}</p>\n'
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "helper.vala").write_text(
                'string helper (Companion companion) { return ""; }\n'
                '#if !VR_TEST_BUILD\nint main () { return 0; }\n#endif\n', encoding="utf-8")
            (root / "companion.vr").write_text("@component Companion\n\n<p>Companion</p>\n", encoding="utf-8")
            (root / "active.vr").write_text(source, encoding="utf-8")
            sources = project_sources(root, root / "active.vr",
                                      ["active.vr", "helper.vala", "missing.vala", "companion.vr", "./helper.vala"])
            self.assertEqual(sources, [root / "helper.vala", root / "companion.vr"])
            (problem,) = page_diagnostics(source, vala_options(), sources)
            self.assertIn("absent", problem["message"])
            self.assertEqual(problem["start"], source.index("absent"))
            analyzed = analyze(source, vala_options(), sources)
            self.assertIn("-D", analyzed["valaOptions"])
            self.assertIn("VR_TEST_BUILD", analyzed["valaOptions"])
            self.assertEqual([c["kind"] for c in analyzed["companionSources"]], ["vala", "vr"])
            self.assertEqual(analyzed["companionSources"][0]["path"], str(root / "helper.vala"))
            self.assertIn("class Companion", analyzed["companionSources"][1]["generated"])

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
