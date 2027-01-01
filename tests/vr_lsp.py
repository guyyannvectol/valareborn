#!/usr/bin/env python3
"""End-to-end LSP tests for tools/vr-lsp.py (.vr directives, HTML, Vala completion & strict diagnostics)."""

from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
VR_LSP = ROOT / "tools" / "vr-lsp.py"
sys.path.insert(0, str(ROOT / "tools"))

import importlib.util  # noqa: E402

spec = importlib.util.spec_from_file_location("vr_lsp", VR_LSP)
vr_lsp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vr_lsp)


class LspClient:
    """Minimal stdio JSON-RPC client for testing tools/vr-lsp.py as a real subprocess."""

    def __init__(self, extra_args: list[str] | None = None, root_dir: Path = ROOT):
        self.root_dir = root_dir
        self.proc = subprocess.Popen(
            [sys.executable, "-B", str(VR_LSP), *(extra_args or [])],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        self.next_id = 1
        self.diagnostics: dict[str, list[dict]] = {}

    def _send(self, payload: dict) -> None:
        raw = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        assert self.proc.stdin is not None
        self.proc.stdin.write(f"Content-Length: {len(raw)}\r\n\r\n".encode("ascii") + raw)
        self.proc.stdin.flush()

    def _read(self) -> dict:
        assert self.proc.stdout is not None
        headers = {}
        while True:
            line = self.proc.stdout.readline()
            if not line:
                stderr = self.proc.stderr.read().decode(errors="replace") if self.proc.stderr else ""
                raise EOFError(f"vr-lsp exited unexpectedly. stderr:\n{stderr}")
            if line in (b"\r\n", b"\n"):
                break
            k, v = line.decode("ascii").split(":", 1)
            headers[k.strip().lower()] = v.strip()
        length = int(headers["content-length"])
        return json.loads(self.proc.stdout.read(length).decode("utf-8"))

    def request(self, method: str, params: dict) -> dict:
        req_id = self.next_id
        self.next_id += 1
        self._send({"jsonrpc": "2.0", "id": req_id, "method": method, "params": params})
        while True:
            msg = self._read()
            if msg.get("method") == "textDocument/publishDiagnostics":
                p = msg["params"]
                self.diagnostics[p["uri"]] = p["diagnostics"]
                continue
            if msg.get("id") == req_id:
                return msg

    def notify(self, method: str, params: dict, expect_diagnostics: bool = False) -> list[dict] | None:
        self._send({"jsonrpc": "2.0", "method": method, "params": params})
        if expect_diagnostics:
            msg = self._read()
            assert msg.get("method") == "textDocument/publishDiagnostics", msg
            p = msg["params"]
            self.diagnostics[p["uri"]] = p["diagnostics"]
            return p["diagnostics"]
        return None

    def initialize(self, snippet_support: bool = True) -> dict:
        resp = self.request("initialize", {
            "processId": os.getpid(),
            "rootUri": self.root_dir.resolve().as_uri(),
            "capabilities": {
                "textDocument": {
                    "completion": {"completionItem": {"snippetSupport": snippet_support}},
                }
            },
        })
        self.notify("initialized", {})
        return resp["result"]

    def close(self) -> None:
        try:
            self.request("shutdown", {})
            self.notify("exit", {})
            self.proc.wait(timeout=5)
        finally:
            if self.proc.poll() is None:
                self.proc.kill()
                self.proc.wait(timeout=5)
            for stream in (self.proc.stdin, self.proc.stdout, self.proc.stderr):
                if stream is not None:
                    stream.close()


def position_of(text: str, marker: str) -> tuple[str, dict[str, int]]:
    """Return (text_without_marker, lsp_position) where marker '|' marks cursor."""
    idx = text.index(marker)
    clean = text[:idx] + text[idx + len(marker):]
    return clean, vr_lsp.offset_to_position(clean, idx)


class VrLspTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="vr-lsp-test-")
        self.tmp_dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def _uri(self, name: str = "sample.vr") -> str:
        return (self.tmp_dir / name).resolve().as_uri()

    def test_directives_blocks_and_html_completion(self):
        client = LspClient(["--no-vls", "--no-valac"])
        try:
            init = client.initialize(snippet_support=True)
            self.assertEqual(init["serverInfo"]["name"], "valareborn-vr-lsp")

            # 1. Incomplete header directive @rendermode
            src, pos = position_of('@component Demo\n@page "/"\n@rendermode |\n', "|")
            uri = self._uri("header.vr")
            client.notify("textDocument/didOpen", {
                "textDocument": {"uri": uri, "languageId": "vr", "version": 1, "text": src}
            }, expect_diagnostics=True)
            comp = client.request("textDocument/completion", {
                "textDocument": {"uri": uri}, "position": pos,
            })["result"]
            labels = {item["label"] for item in comp["items"]}
            self.assertEqual(labels, {"Static", "InteractiveServer", "InteractiveWebAssembly", "InteractiveAuto"})

            # 2. Directive names filter out already-used directives
            src2, pos2 = position_of('@component Demo\n@page "/"\n@|\n', "|")
            client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 2},
                "contentChanges": [{"text": src2}],
            }, expect_diagnostics=True)
            comp2 = client.request("textDocument/completion", {
                "textDocument": {"uri": uri}, "position": pos2,
            })["result"]
            labels2 = {item["label"] for item in comp2["items"]}
            self.assertNotIn("@component", labels2)
            self.assertNotIn("@page", labels2)
            self.assertIn("@rendermode", labels2)
            self.assertIn("@prerender", labels2)
            self.assertIn("@factory", labels2)
            self.assertIn("@code", labels2)

            # 3. Control blocks in markup with @state collection pre-filled
            src3, pos3 = position_of('@component ListPage\n@state articles v1\n\n@|\n', "|")
            client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 3},
                "contentChanges": [{"text": src3}],
            }, expect_diagnostics=True)
            comp3 = client.request("textDocument/completion", {
                "textDocument": {"uri": uri}, "position": pos3,
            })["result"]
            by_label = {item["label"]: item for item in comp3["items"]}
            self.assertIn("@if", by_label)
            self.assertIn("@foreach", by_label)
            self.assertIn("in articles", by_label["@foreach"]["textEdit"]["newText"])

            # 4. HTML tags & declarative attributes (@onclick, @onsubmit, @bind*)
            for snippet, expected_subset in (
                ("@component T\n\n<but|\n", {"button"}),
                ("@component T\n\n<button @on|>\n", {"@onclick"}),
                ("@component T\n\n<form @on|>\n", {"@onsubmit"}),
                ("@component T\n\n<input @bi|>\n", {"@bind", "@bind:input", "@bind:after"}),
                ("@component T\n\n<a data-vr|>\n", {"data-vr-full-load", "data-vr-focus", "data-vr-state"}),
                ("@component T\n\n<section><p>Hi</|\n", {"</p>"}),
            ):
                s, p = position_of(snippet, "|")
                client.notify("textDocument/didChange", {
                    "textDocument": {"uri": uri, "version": 4},
                    "contentChanges": [{"text": s}],
                }, expect_diagnostics=True)
                res = client.request("textDocument/completion", {
                    "textDocument": {"uri": uri}, "position": p,
                })["result"]
                got = {item["label"] for item in res["items"]}
                self.assertTrue(expected_subset <= got, f"Expected {expected_subset} in {got} for {snippet!r}")

            # 5. Hover documentation on @rendermode and @onclick
            s_hover, p_hover = position_of('@component T\n@page "/"\n@ren|dermode Static\n<button @on|click="go">+</button>\n', "|")
            # Remove second marker too
            s_hover = s_hover.replace("|", "")
            client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 5},
                "contentChanges": [{"text": s_hover}],
            }, expect_diagnostics=True)
            hover = client.request("textDocument/hover", {
                "textDocument": {"uri": uri}, "position": p_hover,
            })["result"]
            self.assertIsNotNone(hover)
            self.assertIn("InteractiveServer", hover["contents"]["value"])
        finally:
            client.close()

    def test_strict_diagnostics_pages_and_valac(self):
        has_vapi = bool(vr_lsp.discover_vala_options(ROOT))
        client = LspClient(["--no-vls"])
        try:
            client.initialize(snippet_support=False)
            uri = self._uri("diag.vr")

            # Strict pages.py error on bad @rendermode
            bad_directive = '@component Broken\n@page "/"\n@rendermode Invalide\n\n<p>OK</p>\n'
            diags = client.notify("textDocument/didOpen", {
                "textDocument": {"uri": uri, "languageId": "vr", "version": 1, "text": bad_directive},
            }, expect_diagnostics=True)
            self.assertEqual(len(diags), 1)
            self.assertEqual(diags[0]["source"], "ValaReborn")
            self.assertEqual(diags[0]["range"]["start"]["line"], 2)
            self.assertIn("mode de rendu inconnu", diags[0]["message"])

            # Strict pages.py error on unclosed interpolation
            unclosed = "@component Broken\n\n<p>{{ count.</p>\n"
            diags = client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 2},
                "contentChanges": [{"text": unclosed}],
            }, expect_diagnostics=True)
            self.assertEqual(len(diags), 1)
            self.assertIn("non fermée", diags[0]["message"])

            if has_vapi and shutil.which("valac"):
                # Strict valac error mapped back to exact .vr line/col (with emoji UTF-16 offset)
                bad_vala = (
                    "@component ValaErr\n\n"
                    '<p>😀 {{ "é😀" + inconnu }}</p>\n'
                    "@code {\n    private int count;\n}\n"
                )
                diags = client.notify("textDocument/didChange", {
                    "textDocument": {"uri": uri, "version": 3},
                    "contentChanges": [{"text": bad_vala}],
                }, expect_diagnostics=True)
                self.assertTrue(any(d["source"] == "valac" and "inconnu" in d["message"] for d in diags), diags)
                err = next(d for d in diags if d["source"] == "valac")
                self.assertEqual(err["range"]["start"]["line"], 2)

                # Valid page produces zero errors
                valid = (ROOT / "examples" / "interactive_form.vr").read_text(encoding="utf-8")
                diags = client.notify("textDocument/didChange", {
                    "textDocument": {"uri": uri, "version": 4},
                    "contentChanges": [{"text": valid}],
                }, expect_diagnostics=True)
                errors = [d for d in diags if d["severity"] == 1]
                self.assertEqual(errors, [])
        finally:
            client.close()

    def test_light_diagnostics_skips_valac_on_change(self):
        client = LspClient(["--no-vls", "--light-diagnostics"])
        try:
            client.initialize(snippet_support=False)
            uri = self._uri("light.vr")
            bad_vala = "@component Light\n\n<p>{{ inconnu }}</p>\n"
            # On change, --light-diagnostics runs pages.py only (fast on modest hardware).
            client.notify("textDocument/didOpen", {
                "textDocument": {"uri": uri, "languageId": "vr", "version": 1, "text": "@component Light\n\n<p>OK</p>\n"},
            }, expect_diagnostics=True)
            diags_change = client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 2},
                "contentChanges": [{"text": bad_vala}],
            }, expect_diagnostics=True)
            self.assertEqual(diags_change, [])
            # On save, full valac diagnostics run (if VAPI is available).
            diags_save = client.notify("textDocument/didSave", {
                "textDocument": {"uri": uri},
                "text": bad_vala,
            }, expect_diagnostics=True)
            if vr_lsp.discover_vala_options(ROOT) and shutil.which("valac"):
                self.assertTrue(any(d["source"] == "valac" for d in diags_save), diags_save)
        finally:
            client.close()

    @unittest.skipUnless(
        shutil.which("vala-language-server") and vr_lsp.discover_vala_options(ROOT),
        "requires vala-language-server and ValaReborn VAPI",
    )
    def test_vala_completion_and_definition_with_vls_even_when_incomplete(self):
        client = LspClient()
        try:
            client.initialize(snippet_support=True)
            uri = self._uri("vls_incomplete.vr")

            # Regression case 1: incomplete directive + unclosed interpolation `{{ count.` + unclosed `@code {`
            src_interp, pos_interp = position_of(
                "@component CounterPage\n"
                "@rendermode \n\n"
                "<output>{{ count.|</output>\n"
                "@code {\n"
                "    private int count = 0;\n",
                "|",
            )
            client.notify("textDocument/didOpen", {
                "textDocument": {"uri": uri, "languageId": "vr", "version": 1, "text": src_interp},
            }, expect_diagnostics=True)
            comp = client.request("textDocument/completion", {
                "textDocument": {"uri": uri},
                "position": pos_interp,
                "context": {"triggerKind": 2, "triggerCharacter": "."},
            })["result"]
            labels = {item["label"] for item in comp["items"]}
            self.assertIn("to_string", labels, f"Expected to_string in {sorted(labels)[:20]}")

            # Regression case 2: incomplete `@code {` without closing `}`
            src_code, pos_code = position_of(
                "@component CounterPage\n\n"
                "<p>Test</p>\n"
                "@code {\n"
                "    private string message = \"bonjour\";\n"
                "    private int measure () {\n"
                "        return message.|\n",
                "|",
            )
            client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 2},
                "contentChanges": [{"text": src_code}],
            }, expect_diagnostics=True)
            comp_code = client.request("textDocument/completion", {
                "textDocument": {"uri": uri},
                "position": pos_code,
                "context": {"triggerKind": 2, "triggerCharacter": "."},
            })["result"]
            code_labels = {item["label"] for item in comp_code["items"]}
            self.assertIn("length", code_labels, f"Expected string.length in {sorted(code_labels)[:20]}")

            # Regression case 3: Go to definition from {{ count.to_string () }} back to @code in the .vr file
            src_def, pos_def = position_of(
                "@component CounterPage\n\n"
                "<output>{{ cou|nt.to_string () }}</output>\n"
                "@code {\n"
                "    private int count = 0;\n"
                "}\n",
                "|",
            )
            client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 3},
                "contentChanges": [{"text": src_def}],
            }, expect_diagnostics=True)
            locs = client.request("textDocument/definition", {
                "textDocument": {"uri": uri},
                "position": pos_def,
            })["result"]
            self.assertTrue(locs, "Expected definition location for count")
            self.assertEqual(locs[0]["uri"], uri)
            self.assertEqual(locs[0]["range"]["start"]["line"], 4)

            # Regression case 4: Vala completion inside @onclick="..." attribute value
            src_attr, pos_attr = position_of(
                "@component CounterPage\n\n"
                '<button @onclick="inc|">+</button>\n'
                "@code {\n"
                "    private void incrementer () {}\n"
                "}\n",
                "|",
            )
            client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 4},
                "contentChanges": [{"text": src_attr}],
            }, expect_diagnostics=True)
            comp_attr = client.request("textDocument/completion", {
                "textDocument": {"uri": uri},
                "position": pos_attr,
            })["result"]
            attr_labels = {item["label"] for item in comp_attr["items"]}
            self.assertIn("incrementer", attr_labels, f"Expected incrementer in {sorted(attr_labels)[:20]}")
        finally:
            client.close()

    @unittest.skipUnless(
        shutil.which("valac") and vr_lsp.discover_vala_options(ROOT),
        "requires valac and ValaReborn VAPI",
    )
    def test_project_companion_sources_diagnostics(self):
        # Create an isolated starter-like app directory with helper.vala + pages/companion.vr + pages/active.vr.
        project_dir = self.tmp_dir / "app"
        pages_dir = project_dir / "pages"
        pages_dir.mkdir(parents=True)
        (project_dir / "meson.build").write_text("project('demo', 'vala')\n", encoding="utf-8")
        (project_dir / "helper.vala").write_text(
            "public class VisitCounter : GLib.Object {\n"
            "    public string label () { return \"ok\"; }\n"
            "}\n"
            "string format_companion (Companion c) { return c.render (); }\n"
            "#if !VR_TEST_BUILD\n"
            "int main () { return 0; }\n"
            "#endif\n",
            encoding="utf-8",
        )
        (pages_dir / "companion.vr").write_text(
            "@component Companion\n\n<p>Compagnon</p>\n",
            encoding="utf-8",
        )
        active_path = pages_dir / "active.vr"
        active_ok = (
            "@component ActivePage\n\n"
            "<p>{{ format_companion (new Companion ()) + counter.label () }}</p>\n"
            "@code {\n"
            "    private VisitCounter counter = new VisitCounter ();\n"
            "}\n"
        )
        active_path.write_text(active_ok, encoding="utf-8")
        active_uri = active_path.resolve().as_uri()

        # Pass VR_VAPIDIR if running without installed .deb so valac resolves valareborn in temp project_dir.
        env_backup = os.environ.get("VR_VAPIDIR")
        opts = vr_lsp.discover_vala_options(ROOT)
        vapidir = next((o.split("=", 1)[1] for o in opts if o.startswith("--vapidir=")), None)
        extra = ["--no-vls"]
        if vapidir and not (Path(vapidir) / "valareborn.deps").is_file():
            # Source-tree build: pass deps packages explicitly since project_dir is outside ROOT.
            extra.extend(["--pkg=gio-2.0", "--pkg=libsoup-3.0"])
        if vapidir:
            os.environ["VR_VAPIDIR"] = vapidir
        try:
            client = LspClient(extra, root_dir=project_dir)
            try:
                client.initialize(snippet_support=False)
                diags_ok = client.notify("textDocument/didOpen", {
                    "textDocument": {"uri": active_uri, "languageId": "vr", "version": 1, "text": active_ok},
                }, expect_diagnostics=True)
                self.assertEqual([d for d in diags_ok if d["severity"] == 1], [], diags_ok)

                active_bad = active_ok.replace("counter.label ()", "absent_symbol")
                diags_bad = client.notify("textDocument/didChange", {
                    "textDocument": {"uri": active_uri, "version": 2},
                    "contentChanges": [{"text": active_bad}],
                }, expect_diagnostics=True)
                self.assertTrue(
                    any(d["source"] == "valac" and "absent_symbol" in d["message"] for d in diags_bad),
                    diags_bad,
                )
            finally:
                client.close()

            # With --no-project-sources, VisitCounter is unknown as expected.
            isolated = LspClient([*extra, "--no-project-sources"], root_dir=project_dir)
            try:
                isolated.initialize(snippet_support=False)
                diags_iso = isolated.notify("textDocument/didOpen", {
                    "textDocument": {"uri": active_uri, "languageId": "vr", "version": 1, "text": active_ok},
                }, expect_diagnostics=True)
                self.assertTrue(any(d["source"] == "valac" for d in diags_iso), diags_iso)
            finally:
                isolated.close()
        finally:
            if env_backup is None:
                os.environ.pop("VR_VAPIDIR", None)
            else:
                os.environ["VR_VAPIDIR"] = env_backup

    @unittest.skipUnless(
        shutil.which("vala-language-server") and vr_lsp.discover_vala_options(ROOT),
        "requires vala-language-server and ValaReborn VAPI",
    )
    def test_project_companion_sources_vls_completion_and_definition(self):
        project_dir = self.tmp_dir / "vls-app"
        pages_dir = project_dir / "pages"
        pages_dir.mkdir(parents=True)
        (project_dir / "meson.build").write_text("project('vlsdemo', 'vala')\n", encoding="utf-8")
        helper_path = project_dir / "helper.vala"
        helper_path.write_text(
            "public class VisitCounter : GLib.Object {\n"
            "    public string label () { return \"ok\"; }\n"
            "}\n"
            "#if !VR_TEST_BUILD\n"
            "int main () { return 0; }\n"
            "#endif\n",
            encoding="utf-8",
        )
        companion_path = pages_dir / "companion.vr"
        companion_path.write_text(
            "@component Companion\n\n"
            "<p>{{ greeting () }}</p>\n"
            "@code {\n"
            "    public string greeting () {\n"
            "        return \"bonjour\";\n"
            "    }\n"
            "}\n",
            encoding="utf-8",
        )
        active_path = pages_dir / "active.vr"
        active_uri = active_path.resolve().as_uri()
        helper_uri = helper_path.resolve().as_uri()
        companion_uri = companion_path.resolve().as_uri()

        env_backup = os.environ.get("VR_VAPIDIR")
        opts = vr_lsp.discover_vala_options(ROOT)
        vapidir = next((o.split("=", 1)[1] for o in opts if o.startswith("--vapidir=")), None)
        extra: list[str] = []
        if vapidir and not (Path(vapidir) / "valareborn.deps").is_file():
            extra.extend(["--pkg=gio-2.0", "--pkg=libsoup-3.0"])
        if vapidir:
            os.environ["VR_VAPIDIR"] = vapidir
        try:
            client = LspClient(extra, root_dir=project_dir)
            try:
                client.initialize(snippet_support=True)

                # 1. Incomplete interpolation completion on symbol declared in helper.vala
                src_helper_comp, pos_helper_comp = position_of(
                    "@component ActivePage\n\n"
                    "<p>{{ counter.|</p>\n"
                    "@code {\n"
                    "    private VisitCounter counter = new VisitCounter ();\n",
                    "|",
                )
                client.notify("textDocument/didOpen", {
                    "textDocument": {"uri": active_uri, "languageId": "vr", "version": 1, "text": src_helper_comp},
                }, expect_diagnostics=True)
                comp_helper = client.request("textDocument/completion", {
                    "textDocument": {"uri": active_uri},
                    "position": pos_helper_comp,
                    "context": {"triggerKind": 2, "triggerCharacter": "."},
                })["result"]
                helper_labels = {item["label"] for item in comp_helper["items"]}
                self.assertIn("label", helper_labels, f"Expected VisitCounter.label in {sorted(helper_labels)[:20]}")

                # 2. Completion on symbol declared in companion .vr page
                src_comp_vr, pos_comp_vr = position_of(
                    "@component ActivePage\n\n"
                    "<p>{{ other.|</p>\n"
                    "@code {\n"
                    "    private Companion other = new Companion ();\n"
                    "}\n",
                    "|",
                )
                client.notify("textDocument/didChange", {
                    "textDocument": {"uri": active_uri, "version": 2},
                    "contentChanges": [{"text": src_comp_vr}],
                }, expect_diagnostics=True)
                comp_vr = client.request("textDocument/completion", {
                    "textDocument": {"uri": active_uri},
                    "position": pos_comp_vr,
                    "context": {"triggerKind": 2, "triggerCharacter": "."},
                })["result"]
                vr_labels = {item["label"] for item in comp_vr["items"]}
                self.assertIn("greeting", vr_labels, f"Expected Companion.greeting in {sorted(vr_labels)[:20]}")

                # 3. Definition (gd) jumps into helper.vala and companion.vr (remapped from temp .vala!)
                src_def, pos_def_helper = position_of(
                    "@component ActivePage\n\n"
                    "<p>{{ counter.lab|el () + other.greeting () }}</p>\n"
                    "@code {\n"
                    "    private VisitCounter counter = new VisitCounter ();\n"
                    "    private Companion other = new Companion ();\n"
                    "}\n",
                    "|",
                )
                client.notify("textDocument/didChange", {
                    "textDocument": {"uri": active_uri, "version": 3},
                    "contentChanges": [{"text": src_def}],
                }, expect_diagnostics=True)
                locs_helper = client.request("textDocument/definition", {
                    "textDocument": {"uri": active_uri},
                    "position": pos_def_helper,
                })["result"]
                self.assertTrue(locs_helper, "Expected definition location in helper.vala")
                self.assertEqual(locs_helper[0]["uri"], helper_uri)
                self.assertEqual(locs_helper[0]["range"]["start"]["line"], 1)

                # Definition on Companion.greeting () jumps back to pages/companion.vr line 4!
                _, pos_def_vr = position_of(
                    "@component ActivePage\n\n"
                    "<p>{{ counter.label () + other.gree|ting () }}</p>\n"
                    "@code {\n"
                    "    private VisitCounter counter = new VisitCounter ();\n"
                    "    private Companion other = new Companion ();\n"
                    "}\n",
                    "|",
                )
                locs_vr = client.request("textDocument/definition", {
                    "textDocument": {"uri": active_uri},
                    "position": pos_def_vr,
                })["result"]
                self.assertTrue(locs_vr, "Expected remapped definition location in pages/companion.vr")
                self.assertEqual(locs_vr[0]["uri"], companion_uri)
                self.assertEqual(locs_vr[0]["range"]["start"]["line"], 4)

                # 4. Hover on counter.label () shows Vala signature from helper.vala
                hover = client.request("textDocument/hover", {
                    "textDocument": {"uri": active_uri},
                    "position": pos_def_helper,
                })["result"]
                self.assertIsNotNone(hover)
                self.assertIn("label", json.dumps(hover))
            finally:
                client.close()
        finally:
            if env_backup is None:
                os.environ.pop("VR_VAPIDIR", None)
            else:
                os.environ["VR_VAPIDIR"] = env_backup

    def test_wasm_string_bind_completion_and_diagnostics(self):
        client = LspClient(["--no-vls", "--no-valac"])
        try:
            client.initialize(snippet_support=True)
            uri = self._uri("wasm_note.vr")

            # Valid Wasm page with string + @bind:input + @if note != ""
            valid = (
                '@component WasmNote\n'
                '@page "/wasm-note/"\n'
                '@rendermode InteractiveWebAssembly\n\n'
                '<input type="text" @bind:input="note">\n'
                '@if note != ""\n'
                '<p>{{ note }}</p>\n'
                '@endif\n'
                '@code {\n'
                '    private string note = "";\n'
                '}\n'
            )
            diags = client.notify("textDocument/didOpen", {
                "textDocument": {"uri": uri, "languageId": "vr", "version": 1, "text": valid},
            }, expect_diagnostics=True)
            self.assertEqual(diags, [])

            # Completion on incomplete @bind: attribute inside Wasm page
            incomplete, pos = position_of(
                '@component WasmNote\n'
                '@page "/wasm-note/"\n'
                '@rendermode InteractiveWebAssembly\n\n'
                '<input type="text" @bind:|\n'
                '@if note != ""\n'
                '<p>{{ note }}</p>\n'
                '@endif\n'
                '@code {\n'
                '    private string note = "";\n'
                '}\n',
                "|",
            )
            client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 2},
                "contentChanges": [{"text": incomplete}],
            }, expect_diagnostics=True)
            comp = client.request("textDocument/completion", {
                "textDocument": {"uri": uri}, "position": pos,
            })["result"]
            labels = {item["label"] for item in comp["items"]}
            self.assertIn("@bind:input", labels)
            self.assertIn("@bind:after", labels)

            # Valid Wasm page combining @state + scalar fields + <select @bind> + <textarea @bind:input> + @if int comparisons
            combined = (
                '@component FilteredWasm\n'
                '@page "/filtered-wasm/"\n'
                '@rendermode InteractiveAuto\n'
                '@state items v1\n\n'
                '<input type="text" @bind:input="filter">\n'
                '<select @bind="priority"><option value="normal">Normal</option></select>\n'
                '<textarea @bind:input="memo"></textarea>\n'
                '<input type="number" @bind:input="limit">\n'
                '<output>{{ edits.to_string () }}</output>\n'
                '@if edits > 0 && edits < limit\n'
                '<p>Modifié</p>\n'
                '@endif\n'
                '@if (priority == "express" || items.length == 0) && edits < limit\n'
                '<p>Prioritaire ou vide</p>\n'
                '@endif\n'
                '<ul>\n'
                '@foreach item in items\n'
                '  @if matches (item.text)\n'
                '  <li>{{ item.text }}</li>\n'
                '  @endif\n'
                '@endforeach\n'
                '</ul>\n'
                '@code {\n'
                '    private int edits = 0;\n'
                '    private int limit = 5;\n'
                '    private string filter = "";\n'
                '    private string priority = "normal";\n'
                '    private string memo = "";\n'
                '    private bool matches (string text) { return filter == "" || text == filter; }\n'
                '}\n'
            )
            diags_combined = client.notify("textDocument/didChange", {
                "textDocument": {"uri": uri, "version": 3},
                "contentChanges": [{"text": combined}],
            }, expect_diagnostics=True)
            self.assertEqual(diags_combined, [])

            # Completion on <select @bi and <textarea @bi in a Wasm page
            for tag_snippet in (
                '@component W\n@page "/w/"\n@rendermode InteractiveWebAssembly\n\n<select @bi|>\n',
                '@component W\n@page "/w/"\n@rendermode InteractiveWebAssembly\n\n<textarea @bi|>\n',
            ):
                s_tag, p_tag = position_of(tag_snippet, "|")
                client.notify("textDocument/didChange", {
                    "textDocument": {"uri": uri, "version": 4},
                    "contentChanges": [{"text": s_tag}],
                }, expect_diagnostics=True)
                comp_tag = client.request("textDocument/completion", {
                    "textDocument": {"uri": uri}, "position": p_tag,
                })["result"]
                tag_labels = {item["label"] for item in comp_tag["items"]}
                self.assertIn("@bind", tag_labels)
                self.assertIn("@bind:input", tag_labels)
        finally:
            client.close()


if __name__ == "__main__":
    unittest.main()
