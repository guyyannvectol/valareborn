"""Build the generated starter as an external Meson consumer and exercise it over HTTP."""

from base64 import b64decode
from contextlib import closing
from http.client import HTTPConnection, IncompleteRead, RemoteDisconnected
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
from urllib.parse import urlencode


FACTORY_PAGE = """\
@component FactoryPage
@page "/fabrique/{number}/"
@factory
@title "Fabrique"
@rendermode InteractiveServer
@prerender true

<output>{{ count.to_string () }}</output>
<button @onclick="incrementer">Incrémenter</button>

@code {
    private int count;

    public FactoryPage (int number, VisitCounter visits) {
        count = number + visits.next ();
    }

    private void incrementer () {
        count++;
    }
}
"""


def request(port, method, path, expected=200, data=None):
    headers = {} if data is None else {"Content-Type": "application/x-www-form-urlencoded"}
    with closing(HTTPConnection("127.0.0.1", port, timeout=2)) as client:
        client.request(method, path, data, headers)
        response = client.getresponse()
        body = response.read().decode()
        assert response.status == expected, (method, path, response.status, body)
        return body


def check_http(app, env=os.environ, *, cli=None, port=None, title="Bienvenue dans ValaReborn",
               reload=False, counter=True, node=None, factory=False):
    if port is None:
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            port = listener.getsockname()[1]
        env = {**env, "PORT": str(port)}

    command = [cli, "run"] if cli else [app / "build" / "vr-app"]
    with (tempfile.TemporaryFile(mode="w+", encoding="utf-8") as log,
          subprocess.Popen(command, cwd=app, env=env, stdout=log, stderr=subprocess.STDOUT,
                           start_new_session=True) as server):
        try:
            deadline = time.monotonic() + (60 if cli else 5)
            while True:
                assert server.poll() is None, "Le serveur généré a quitté prématurément"
                try:
                    home = request(port, "GET", "/")
                    break
                except ConnectionRefusedError:
                    if time.monotonic() >= deadline:
                        raise
                    time.sleep(0.05)

            assert f"<h1>{title}</h1>" in home
            assert 'href="/formulaire/"' in home
            assert "body" in request(port, "GET", "/_vr/style.css")
            form = request(port, "GET", "/formulaire/")
            assert '<form method="post" action="/formulaire/">' in form
            assert 'name="nom"' in form
            invalid = request(port, "POST", "/formulaire/", 422, "nom=")
            assert 'role="alert"' in invalid and "Champ obligatoire : Nom" in invalid
            preview = request(port, "POST", "/formulaire/", data=urlencode({"nom": "  Élodie <3  "}))
            assert "<p>Bonjour, Élodie &lt;3 !</p>" in preview and "Élodie <3" not in preview
            request(port, "POST", "/formulaire/", 400, "nom=%GG")
            assert "Bonjour," not in request(port, "GET", "/formulaire/")
            if counter:
                assert "<output>0</output>" in request(port, "GET", "/compteur/")
            if cli:
                # The address is visible while the server is running, even on a pipe.
                log.seek(0)
                assert f"http://127.0.0.1:{port}/" in log.read().splitlines()
            if reload:
                concurrent = subprocess.run([cli, "run", "--no-reload"], cwd=app, env=env,
                                            capture_output=True, text=True, timeout=5)
                assert concurrent.returncode == 1, concurrent
                assert "utilise déjà ce dossier de build" in concurrent.stderr, concurrent
                assert not concurrent.stdout, concurrent
                assert f"<h1>{title}</h1>" in request(port, "GET", "/")

                page = app / "pages" / "home.vr"
                original = page.read_text(encoding="utf-8")
                page.write_text(original.replace("@rendermode Static", "@rendermode Invalid"), encoding="utf-8")
                wait_for(lambda: "mode de rendu inconnu" in log_text(log))
                assert f"<h1>{title}</h1>" in request(port, "GET", "/")
                changed = "Accueil modifié sans relancer la CLI"
                page.write_text(original.replace(title, changed), encoding="utf-8")
                wait_for(lambda: f"<h1>{changed}</h1>" in request(port, "GET", "/"))
                main = app / "main.vala"
                main.write_text(main.read_text(encoding="utf-8").replace('"Nom", 80', '"Votre nom", 80'),
                                encoding="utf-8")
                wait_for(lambda: "Champ obligatoire : Votre nom" in request(port, "POST", "/formulaire/", 422, "nom="))
                assert server.poll() is None
                if factory:
                    check_factory(app, port, log, node)
                if node:
                    check_wasm(page, port, log, node)
        except Exception:
            log.seek(0)
            print(log.read(), end="", flush=True)
            raise
        finally:
            if server.poll() is None:
                os.killpg(server.pid, signal.SIGTERM)
                try:
                    server.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(server.pid, signal.SIGKILL)
                    server.wait()


def log_text(log):
    return os.pread(log.fileno(), os.fstat(log.fileno()).st_size, 0).decode(errors="replace")


def wait_for(predicate):
    deadline = time.monotonic() + 30
    while True:
        try:
            if predicate():
                return
        except (ConnectionRefusedError, ConnectionResetError, RemoteDisconnected, IncompleteRead):
            # A request already in flight can be interrupted when run restarts the server.
            pass
        if time.monotonic() >= deadline:
            raise AssertionError("Le changement n’a pas été pris en compte")
        time.sleep(0.1)


def add_factory_page(app):
    meson = app / "meson.build"
    meson.write_text(meson.read_text(encoding="utf-8").replace("'counter', 'form'", "'counter', 'form', 'factory'"),
                     encoding="utf-8")
    (app / "pages" / "factory.vr").write_text(FACTORY_PAGE, encoding="utf-8")
    main = app / "main.vala"
    source = main.read_text(encoding="utf-8")
    target = "        CounterPage.register (app);\n"
    if target not in source:
        target = "    CounterPage.register (app);\n"
    assert target in source, "CounterPage.register introuvable dans main.vala"
    indent = target[:len(target) - len(target.lstrip(" "))]
    source = source.replace(target, f"""{indent}CounterPage.register (app);
{indent}var visits = new VisitCounter ();
{indent}FactoryPage.register (app, request => {{
{indent}    int number;
{indent}    if (!int.try_parse (request.param ("number") ?? "", out number))
{indent}        return null;
{indent}    return new FactoryPage (number, visits);
{indent}}});
""", 1)
    main.write_text(source + """
class VisitCounter : GLib.Object {
    private int visits;

    public int next () {
        return ++visits;
    }
}
""", encoding="utf-8")


def check_factory(app, port, log, node):
    path = "/fabrique/41/"
    first = request(port, "GET", path)
    assert "<title>Fabrique</title>" in first and "<output>42</output>" in first
    assert 'data-vr-mode="server"' in first and re.search(r'data-vr-ticket="[^"]+"', first)
    request(port, "GET", "/fabrique/introuvable/", 404)
    request(port, "POST", path, 405)
    assert "<output>43</output>" in request(port, "GET", path)
    assert request(port, "HEAD", path) == ""

    page = app / "pages" / "factory.vr"
    page.write_text(FACTORY_PAGE.replace("@factory", "@factory true"), encoding="utf-8")
    wait_for(lambda: "pages/factory.vr:3" in log_text(log))
    assert "<output>45</output>" in request(port, "GET", path)

    source = FACTORY_PAGE.replace('"Fabrique"', '"Fabrique rechargée"').replace("@prerender true", "@prerender false")
    if node:
        source = source.replace("InteractiveServer", "InteractiveAuto")
    page.write_text(source, encoding="utf-8")
    wait_for(lambda: "<title>Fabrique rechargée</title>" in request(port, "GET", path))
    updated = request(port, "GET", path)
    assert "<output>" not in updated
    if node:
        assert 'data-vr-mode="auto"' in updated
        module = re.search(r'data-vr-module="([^"]+)"', updated)[1]
        with closing(HTTPConnection("127.0.0.1", port, timeout=2)) as client:
            client.request("GET", module)
            response = client.getresponse()
            assert response.status == 200 and response.getheader("Content-Type") == "application/wasm"
            assert response.read().startswith(b"\x00asm")
        other = request(port, "GET", "/fabrique/50/")
        first_state = b64decode(re.search(r'data-vr-initial-text="([^"]+)"', updated)[1])
        other_state = b64decode(re.search(r'data-vr-initial-text="([^"]+)"', other)[1])
        assert int(other_state) - int(first_state) == 10
    else:
        assert 'data-vr-mode="server"' in updated


def run_scalar_module(node, port, html, checks):
    module = re.search(r'data-vr-module="([^"]+)"', html)[1]
    with closing(HTTPConnection("127.0.0.1", port, timeout=2)) as client:
        client.request("GET", module)
        response = client.getresponse()
        assert response.status == 200 and response.getheader("Content-Type") == "application/wasm"
        wasm = response.read()
    initial = b64decode(re.search(r'data-vr-initial-text="([^"]+)"', html)[1]).decode()
    subprocess.run([node, "-e", """
        const assert = require("node:assert/strict");
        const api = new WebAssembly.Instance(new WebAssembly.Module(require("node:fs").readFileSync(0))).exports;
        const initial = process.argv[1];
        function put(text) {
            const bytes = new TextEncoder().encode(text + String.fromCharCode(0));
            const pointer = api.malloc(bytes.length);
            new Uint8Array(api.memory.buffer).set(bytes, pointer);
            return pointer;
        }
        function read(pointer) {
            const bytes = new Uint8Array(api.memory.buffer);
            return new TextDecoder().decode(bytes.subarray(pointer, bytes.indexOf(0, pointer)));
        }
        function view(state) {
            return read(api.vr_text_view(state));
        }
        assert.equal(api.vr_text_validate(put(initial)), 1);
    """ + checks, initial], input=wasm, check=True, timeout=5)
    return module


def check_wasm(page, port, log, node):
    source = """\
@component HomePage
@page "/"
@rendermode InteractiveServer

<h1>Bienvenue - age: {{ age.to_string () }}</h1>
<button @onclick="on_click">Click me</button>

@code {
    private int age = 18;

    private void on_click () {
        age = 41;
    }
}
"""
    page.write_text(source, encoding="utf-8")
    wait_for(lambda: 'data-vr-mode="server"' in request(port, "GET", "/"))
    wasm_source = source.replace("InteractiveServer", "InteractiveWebAssembly")
    page.write_text(wasm_source, encoding="utf-8")
    wait_for(lambda: 'data-vr-mode="wasm"' in request(port, "GET", "/"))
    home = request(port, "GET", "/")
    assert "<h1>Bienvenue - age: 18</h1>" in home
    assert "data-vr-ticket" not in home
    module = re.search(r'data-vr-module="([^"]+)"', home)[1]
    with closing(HTTPConnection("127.0.0.1", port, timeout=2)) as client:
        client.request("GET", module)
        response = client.getresponse()
        assert response.status == 200 and response.getheader("Content-Type") == "application/wasm"
        wasm = response.read()
    subprocess.run([node, "-e", """
        const assert = require("node:assert/strict");
        const wasm = require("node:fs").readFileSync(0);
        const module = new WebAssembly.Module(wasm);
        assert.deepEqual(WebAssembly.Module.imports(module), []);
        const api = new WebAssembly.Instance(module).exports;
        const state = api.malloc(3);
        new Uint8Array(api.memory.buffer).set([49, 56, 0], state);
        function read(pointer) {
            const bytes = new Uint8Array(api.memory.buffer);
            return new TextDecoder().decode(bytes.subarray(pointer, bytes.indexOf(0, pointer)));
        }
        assert.equal(api.vr_text_validate(state), 1);
        assert.match(read(api.vr_text_view(state)), /age: 18/);
        const after = api.vr_text_dispatch(state, 1, state + 2);
        assert.equal(read(after), "41");
        assert.match(read(api.vr_text_view(after)), /age: 41/);
    """], input=wasm, check=True, timeout=5)

    multi_source = wasm_source.replace(
        'age: {{ age.to_string () }}', 'age: {{ age.to_string () }}; score: {{ this.score.to_string () }}'
    ).replace("private int age = 18;", "private int age = 18;\n    private int score = -2147483648;").replace(
        "age = 41;", "age = 41;\n        score = 2147483647;"
    )
    page.write_text(multi_source, encoding="utf-8")
    wait_for(lambda: "age: 18; score: -2147483648" in request(port, "GET", "/"))
    multi_module = re.search(r'data-vr-module="([^"]+)"', request(port, "GET", "/"))[1]
    with closing(HTTPConnection("127.0.0.1", port, timeout=2)) as client:
        client.request("GET", multi_module)
        response = client.getresponse()
        assert response.status == 200 and response.getheader("Content-Type") == "application/wasm"
        multi_wasm = response.read()
    subprocess.run([node, "-e", """
        const assert = require("node:assert/strict");
        const module = new WebAssembly.Module(require("node:fs").readFileSync(0));
        assert.deepEqual(WebAssembly.Module.imports(module), []);
        const api = new WebAssembly.Instance(module).exports;
        function put(text) {
            const bytes = new TextEncoder().encode(text + String.fromCharCode(0));
            const pointer = api.malloc(bytes.length);
            new Uint8Array(api.memory.buffer).set(bytes, pointer);
            return pointer;
        }
        function read(pointer) {
            const bytes = new Uint8Array(api.memory.buffer);
            return new TextDecoder().decode(bytes.subarray(pointer, bytes.indexOf(0, pointer)));
        }
        const prefix = "valareborn-ints:age,score:";
        const state = put(prefix + "18,-2147483648");
        assert.equal(api.vr_text_validate(state), 1);
        assert.match(read(api.vr_text_view(state)), /age: 18; score: -2147483648/);
        const after = api.vr_text_dispatch(state, 1, put(""));
        assert.equal(read(after), prefix + "41,2147483647");
        assert.match(read(api.vr_text_view(after)), /age: 41; score: 2147483647/);
        for (const invalid of ["18", "valareborn-ints:score,age:18,0", prefix + "18,2147483648",
                              prefix + "18,-0", prefix + "18,", prefix + "18,0,1"]) {
            const pointer = put(invalid);
            assert.equal(api.vr_text_validate(pointer), 0);
            assert.equal(api.vr_text_dispatch(pointer, 1, put("")), 0);
        }
    """], input=multi_wasm, check=True, timeout=5)

    mixed_source = multi_source.replace(
        'score: {{ this.score.to_string () }}',
        'score: {{ this.score.to_string () }}; visible: {{ visible.to_string () }}; '
        '''{{ this.visible ? "Prête & emballée" : "<En cours>" }}''',
    ).replace("private int score", "private bool visible = true;\n    private int score").replace(
        "age = 41;", "age = 41;\n        visible = !visible;"
    )
    page.write_text(mixed_source, encoding="utf-8")
    wait_for(lambda: "visible: true; Prête &amp; emballée" in request(port, "GET", "/"))
    html = request(port, "GET", "/")
    mixed_module = run_scalar_module(node, port, html, """
        assert.equal(api.vr_text_validate(put(initial.replace(":18,1,", ":18,2,"))), 0);
        assert.match(view(put(initial)), /visible: true; Prête &amp; emballée/);
        const after = api.vr_text_dispatch(put(initial), 1, put(""));
        assert.notEqual(after, 0);
        assert.match(view(after), /visible: false; &lt;En cours&gt;/);
    """)

    page.write_text(mixed_source.replace("this.visible ?", "age ?"), encoding="utf-8")
    wait_for(lambda: "le WebAssembly automatique attend une interpolation" in log_text(log))
    assert mixed_module in request(port, "GET", "/")

    # Automatic WebAssembly with string field, <select @bind>, <textarea @bind:input>, @if int comparisons, @bind checkbox, @onsubmit and @if note != "".
    bound_wasm = """\
@component HomePage
@page "/"
@rendermode InteractiveWebAssembly

<form @onsubmit="save">
  <label>Note <input type="text" @bind:input="note" @bind:after="bump"></label>
  <label><input type="checkbox" @bind="urgent"> Urgent</label>
  <label>Priorité <select @bind="priority"><option value="normal">Normal</option><option value="haute">Haute</option></select></label>
  <label>Détails <textarea @bind:input="details"></textarea></label>
  <input type="number" @bind="limit" @bind:after="bump">
  <button type="submit">Enregistrer</button>
</form>
<output>{{ edits.to_string () }} — {{ urgent ? "Urgent" : "Normal" }}</output>
@if edits == 0
<p class="no-edits">Aucune édition</p>
@endif
@if edits > 0
<p class="has-edits">Modifié</p>
@endif
@if (edits > 0 || urgent) && edits < limit
<p class="under-limit">Sous la limite</p>
@endif
@if priority == "haute" || urgent
<p class="high-priority">Prioritaire</p>
@endif
@if priority != "normal"
<p class="non-normal">Non normal</p>
@endif
@if note != ""
<p class="preview">{{ note }}</p>
@else
<p class="empty">Vide</p>
@endif
<p class="priority">{{ priority }}</p>
<p class="details">{{ details }}</p>
<p class="saved">{{ saved }}</p>

@code {
    private int edits = 0;
    private int limit = 3;
    private bool urgent = false;
    private string note = "";
    private string priority = "normal";
    private string details = "";
    private string saved = "aucune";

    private void bump () {
        edits++;
    }

    private void save (string payload) {
        saved = note;
    }
}
"""
    page.write_text(bound_wasm, encoding="utf-8")
    wait_for(lambda: '<p class="empty">Vide</p>' in request(port, "GET", "/"))
    bound_html = request(port, "GET", "/")
    assert 'data-vr-mode="wasm"' in bound_html
    assert 'data-vr-bind="input"' in bound_html
    assert 'data-vr-bind="change"' in bound_html
    assert 'data-vr-value="normal"' in bound_html
    bound_module = run_scalar_module(node, port, bound_html, """
        assert.ok(initial.startsWith("valareborn-fields:edits=int,limit=int,urgent=bool,note=string,priority=string,details=string,saved=string:"));
        assert.equal(api.vr_text_validate(put("valareborn-fields:edits=int,limit=int,urgent=bool,note=string,priority=string,details=string,saved=string:0,3,0,99:ab,6:normal,0:,0:")), 0);
        assert.equal(api.vr_text_validate(put("valareborn-fields:edits=int,limit=int,urgent=bool,note=string,priority=string,details=string,saved=string:0,3,0,01:a,6:normal,0:,0:")), 0);
        assert.equal(api.vr_text_validate(put(initial + "extra")), 0);
        let state = put(initial);
        assert.match(view(state), /<p class="empty">Vide<\\/p>/);
        assert.match(view(state), /<p class="no-edits">Aucune édition<\\/p>/);
        assert.ok(!view(state).includes('class="under-limit"'));
        assert.ok(!view(state).includes('class="high-priority"'));
        assert.ok(!view(state).includes('class="non-normal"'));
        // Event 1: @onsubmit="save", Event 2: @bind:input="note" + @bind:after="bump",
        // Event 3: @bind="urgent", Event 4: @bind="priority" (<select>), Event 5: @bind:input="details" (<textarea>)
        state = api.vr_text_dispatch(state, 2, put("Café, <A & B>"));
        assert.notEqual(state, 0);
        let html = view(state);
        assert.ok(html.includes("<output>1 — Normal</output>"));
        assert.ok(html.includes('<p class="has-edits">Modifié</p>'));
        assert.ok(html.includes('<p class="under-limit">Sous la limite</p>'));
        assert.ok(!html.includes('class="high-priority"'));
        assert.ok(!html.includes('class="no-edits"'));
        assert.ok(html.includes('<p class="preview">Café, &lt;A &amp; B&gt;</p>'));
        assert.ok(html.includes('value="Café, &lt;A &amp; B&gt;"'));
        state = api.vr_text_dispatch(state, 3, put("1"));
        assert.notEqual(state, 0);
        assert.ok(view(state).includes("<output>1 — Urgent</output>"));
        assert.ok(view(state).includes('<p class="high-priority">Prioritaire</p>'));
        assert.ok(view(state).includes(" checked>"));
        state = api.vr_text_dispatch(state, 4, put("haute"));
        assert.notEqual(state, 0);
        assert.ok(view(state).includes('data-vr-value="haute"'));
        assert.ok(view(state).includes('<p class="priority">haute</p>'));
        assert.ok(view(state).includes('<p class="non-normal">Non normal</p>'));
        state = api.vr_text_dispatch(state, 5, put("Ligne 1\\nLigne <2>"));
        assert.notEqual(state, 0);
        assert.ok(view(state).includes('Ligne 1\\nLigne &lt;2&gt;</textarea>'));
        assert.ok(view(state).includes('<p class="details">Ligne 1\\nLigne &lt;2&gt;</p>'));
        state = api.vr_text_dispatch(state, 1, put(""));
        assert.notEqual(state, 0);
        assert.ok(view(state).includes('<p class="saved">Café, &lt;A &amp; B&gt;</p>'));
        assert.equal(api.vr_text_dispatch(state, 3, put("invalid")), 0);
        for (const invalid of ["", "-", "3.2", "1e2", "3 ", "2147483648", "-2147483649"])
            assert.equal(api.vr_text_dispatch(state, 6, put(invalid)), 0);
        state = api.vr_text_dispatch(state, 6, put("-2147483648"));
        assert.ok(view(state).includes('value="-2147483648"'));
        assert.ok(view(state).includes("<output>2 — Urgent</output>"));
    """)

    # Strict diagnostics for mismatched @bind field types & invalid @if comparisons in automatic Wasm.
    page.write_text(bound_wasm.replace('@bind:input="note"', '@bind:input="urgent"'), encoding="utf-8")
    wait_for(lambda: "@bind sur un champ texte attend un champ string" in log_text(log))
    assert bound_module in request(port, "GET", "/")
    page.write_text(bound_wasm.replace('@bind="urgent"', '@bind="note"'), encoding="utf-8")
    wait_for(lambda: "@bind sur une case à cocher attend un champ bool" in log_text(log))
    assert bound_module in request(port, "GET", "/")
    page.write_text(bound_wasm.replace('@if edits > 0', '@if note > 0'), encoding="utf-8")
    wait_for(lambda: "comparaison entière" in log_text(log))
    assert bound_module in request(port, "GET", "/")
    page.write_text(bound_wasm.replace('@if priority == "haute" || urgent', '@if priority == "haute" || urgent && edits > 0'), encoding="utf-8")
    wait_for(lambda: "ne mélangez pas && et ||" in log_text(log))
    assert bound_module in request(port, "GET", "/")

    # Pure @state component preserves the existing valareborn-list:<version>\n state format
    # and supports @if items.length comparisons + {{ items.length.to_string () }} without WASI imports.
    pure_state_wasm = """\
@component HomePage
@page "/"
@rendermode InteractiveWebAssembly
@state items v1

<form @onsubmit="add_item"><input name="vr-payload"><button type="submit">Ajouter</button></form>
<output>{{ items.length.to_string () }}</output>
@if items.length == 0
<p class="pure-empty">Vide</p>
@endif
@if items.length > 0
<p class="pure-nonempty">Peuplée</p>
@endif
<ul>
@foreach item in items
  <li>{{ item.text }}</li>
@endforeach
</ul>

@code {
    private bool add_item (string text) {
        if (text.length == 0 || items.length >= 4)
            return false;
        items += VrListItem () { id = "0", text = text };
        return true;
    }
}
"""
    page.write_text(pure_state_wasm, encoding="utf-8")
    wait_for(lambda: 'class="pure-empty"' in request(port, "GET", "/"))
    pure_html = request(port, "GET", "/")
    run_scalar_module(node, port, pure_html, """
        assert.equal(initial, "valareborn-list:v1\\n");
        let state = put(initial);
        assert.ok(view(state).includes('<p class="pure-empty">Vide</p>'));
        assert.ok(view(state).includes("<output>0</output>"));
        state = api.vr_text_dispatch(state, 1, put("Premier"));
        assert.notEqual(state, 0);
        assert.equal(read(state), "valareborn-list:v1\\n0\\tPremier\\n");
        assert.ok(view(state).includes("<li>Premier</li>"));
        assert.ok(view(state).includes('<p class="pure-nonempty">Peuplée</p>'));
        assert.ok(view(state).includes("<output>1</output>"));
    """)

    # Combined @state + scalar fields (int, bool, string) in automatic WebAssembly.
    combined_wasm = """\
@component HomePage
@page "/"
@rendermode InteractiveWebAssembly
@state items v1

<form @onsubmit="add_item"><input name="vr-payload"><button type="submit">Ajouter</button></form>
<label>Filtre <input type="text" @bind:input="filter" @bind:after="bump"></label>
<label><input type="checkbox" @bind="only_all"> Actif</label>
<button type="button" @onclick="reset_filter">Réinitialiser</button>
<output class="state-summary">{{ edits.to_string () }}:{{ items.length.to_string () }}:{{ only_all ? "Oui" : "Non" }}</output>
@if filter != ""
<p class="filter-echo">{{ filter }}</p>
@endif
<ul>
@foreach item in items
  @if matches (item.text)
  <li>{{ item.text }}</li>
  @endif
@endforeach
</ul>

@code {
    private int edits = 0;
    private bool only_all = false;
    private string filter = "";

    private void bump () { edits++; }
    private void reset_filter () { filter = ""; only_all = false; }

    private bool matches (string text) {
        return filter == "" || text == filter;
    }

    private bool add_item (string text) {
        if (text.length == 0 || items.length >= 4)
            return false;
        string id = items.length == 0 ? "0" : (items.length == 1 ? "1" : "2");
        items += VrListItem () { id = id, text = text };
        edits++;
        return true;
    }
}
"""
    page.write_text(combined_wasm, encoding="utf-8")
    wait_for(lambda: 'class="state-summary"' in request(port, "GET", "/"))
    combined_html = request(port, "GET", "/")
    combined_module = run_scalar_module(node, port, combined_html, """
        assert.equal(initial, "valareborn-state:v1:edits=int,only_all=bool,filter=string:0,0,0:\\n");
        assert.equal(api.vr_text_validate(put("valareborn-list:v1\\n")), 0);
        assert.equal(api.vr_text_validate(put("valareborn-state:v1:edits=int,only_all=bool,filter=string:0,0,9:ab\\n")), 0);
        let state = put(initial);
        state = api.vr_text_dispatch(state, 1, put("Alpha"));
        state = api.vr_text_dispatch(state, 1, put("Bêta"));
        assert.ok(view(state).includes("<output class=\\"state-summary\\">2:2:Non</output>"));
        assert.ok(view(state).includes("<li>Alpha</li>") && view(state).includes("<li>Bêta</li>"));
        state = api.vr_text_dispatch(state, 2, put("Alpha"));
        assert.ok(view(state).includes("<output class=\\"state-summary\\">3:2:Non</output>"));
        assert.ok(view(state).includes('<p class="filter-echo">Alpha</p>'));
        assert.ok(view(state).includes("<li>Alpha</li>") && !view(state).includes("<li>Bêta</li>"));
        state = api.vr_text_dispatch(state, 3, put("1"));
        assert.ok(view(state).includes("<output class=\\"state-summary\\">3:2:Oui</output>"));
        state = api.vr_text_dispatch(state, 4, put(""));
        assert.ok(view(state).includes("<output class=\\"state-summary\\">3:2:Non</output>"));
        assert.ok(view(state).includes("<li>Bêta</li>"));
    """)

    # Strict diagnostics for @state + scalars: binding collection directly & non-portable field.
    page.write_text(combined_wasm.replace('@bind:input="filter"', '@bind:input="items"'), encoding="utf-8")
    wait_for(lambda: "collection @state items" in log_text(log))
    assert combined_module in request(port, "GET", "/")

    broken = wasm_source.replace("age = 41;", 'GLib.Environment.get_variable ("USER");')
    page.write_text(broken, encoding="utf-8")
    line = broken[:broken.index("GLib.")].count("\n") + 1
    wait_for(lambda: f"pages/home.vr:{line}" in log_text(log))
    home = request(port, "GET", "/")
    assert combined_module in home and 'class="state-summary"' in home
    pilot = Path(__file__).resolve().parents[1] / "examples" / "preparation.vr"
    page.write_text(pilot.read_text(encoding="utf-8"), encoding="utf-8")
    wait_for(lambda: "<output>0 / 3 — En cours</output>" in request(port, "GET", "/"))
    home = request(port, "GET", "/")
    assert 'data-vr-mode="auto"' in home
    run_scalar_module(node, port, home, """
        let state = put(initial);
        for (const [event, count] of [[2,0], [1,1], [1,2], [1,3], [1,3], [2,2]]) {
            state = api.vr_text_dispatch(state, event, put(""));
            assert.notEqual(state, 0);
            assert.ok(view(state).includes(`<output>${count} / 3 — ${count === 3 ? "Prête" : "En cours"}</output>`));
        }
    """)
    page.write_text(source, encoding="utf-8")
    wait_for(lambda: 'data-vr-mode="server"' in request(port, "GET", "/"))


def check_recreated_project(app, cli, env=os.environ):
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    env = {**env, "PORT": str(port)}
    legacy = app / "build" / ".valareborn-dev-orphan" / "revision" / "vr-app"
    legacy.parent.mkdir(parents=True)
    shutil.copy2(app / "build" / "vr-app", legacy)
    # A worker launched by an older supervisor can outlive its executable
    # and build directory. Use the real server so it also holds the port.
    with subprocess.Popen([legacy], cwd=app, env=env, stdout=subprocess.DEVNULL) as orphan:
        try:
            wait_for(lambda: request(port, "GET", "/"))
            replacement = app.with_name("application recréée")
            shutil.copytree(app, replacement, ignore=shutil.ignore_patterns("build"))
            shutil.rmtree(app)
            replacement.rename(app)
            assert os.readlink(f"/proc/{orphan.pid}/exe").endswith(" (deleted)")

            title = "Bienvenue dans le projet recréé"
            page = app / "pages" / "home.vr"
            original = page.read_text(encoding="utf-8")
            page.write_text(re.sub(r"<h1>[^<]+</h1>", f"<h1>{title}</h1>", original),
                            encoding="utf-8")
            with (tempfile.TemporaryFile() as log,
                  subprocess.Popen([cli, "run"], cwd=app, env=env, stdout=log,
                                   stderr=subprocess.STDOUT) as server):
                try:
                    assert orphan.wait(timeout=10) == -signal.SIGTERM
                    wait_for(lambda: f"<h1>{title}</h1>" in request(port, "GET", "/"))
                    assert "Session de développement orpheline nettoyée" in log_text(log)
                except Exception:
                    print(log_text(log), flush=True)
                    raise
                finally:
                    server.terminate()
        finally:
            if orphan.poll() is None:
                orphan.kill()


def run(source, meson, directory, node=None):
    app = directory / "application SSR"
    app.mkdir()  # An existing empty directory is accepted.
    command = [source / "tools" / "valareborn", "new"]
    subprocess.run([*command, app], check=True)
    assert not (app / "subprojects").exists()

    occupied = directory / "occupied"
    occupied.mkdir()
    sentinel = occupied / ".keep"
    sentinel.write_text("à conserver", encoding="utf-8")
    refusal = subprocess.run([*command, occupied], capture_output=True, text=True)
    assert refusal.returncode != 0 and "dossier vide" in refusal.stderr
    assert list(occupied.iterdir()) == [sentinel] and sentinel.read_text(encoding="utf-8") == "à conserver"

    # Supply only the files required by the server library; no examples, tests or dev tools.
    framework = app / "subprojects" / "valareborn"
    (framework / "web").mkdir(parents=True)
    (framework / "tools").mkdir()
    for name in ("VERSION", "meson.build", "meson_options.txt", "web/runtime.xml", "web/runtime.js",
                 "web/style.css", "tools/pages.py"):
        shutil.copyfile(source / name, framework / name)
    shutil.copytree(source / "src", framework / "src")

    add_factory_page(app)
    cli = source / "tools" / "valareborn"
    vim_path = subprocess.run([cli, "vim-path"], capture_output=True, text=True, check=True).stdout.strip()
    assert Path(vim_path).resolve() == (source / "editors" / "vim").resolve(), vim_path

    # valareborn doctor verifies SSR toolchain & emits structured JSON with --json.
    doc_proc = subprocess.run([cli, "doctor", "--json"], cwd=app, capture_output=True, text=True, check=True)
    doc = json.loads(doc_proc.stdout)
    assert doc["ssr_ready"] is True, doc
    assert "sections" in doc and "ssr" in doc["sections"] and "editors" in doc["sections"], doc
    subprocess.run([cli, "doctor"], cwd=app, capture_output=True, text=True, check=True)

    # valareborn check validates all .vr pages without building; add-page generates & registers a page in meson.build.
    subprocess.run([cli, "check"], cwd=app, check=True)
    subprocess.run([cli, "add-page", "a_propos", "--title", "À propos", "--mode", "Static"], cwd=app, check=True)
    assert (app / "pages" / "a_propos.vr").is_file()
    assert "'a_propos'" in (app / "meson.build").read_text(encoding="utf-8")
    dup_page = subprocess.run([cli, "add-page", "a_propos"], cwd=app, capture_output=True, text=True)
    assert dup_page.returncode != 0 and "existe déjà" in dup_page.stderr
    subprocess.run([cli, "check"], cwd=app, check=True)
    broken_vr = directory / "broken.vr"
    broken_vr.write_text('@component Broken\n@page "/"\n@rendermode Invalide\n<p>KO</p>\n', encoding="utf-8")
    bad_check = subprocess.run([cli, "check", broken_vr], cwd=app, capture_output=True, text=True)
    assert bad_check.returncode != 0 and "mode de rendu inconnu" in bad_check.stderr

    # valareborn test prepares build/ if absent, compiles and runs Meson tests.
    subprocess.run([cli, "test"], cwd=app, check=True)
    subprocess.run([meson, "configure", "build", "-Dvalareborn:wasi_sysroot=/nonexistent"], cwd=app, check=True)
    subprocess.run([cli, "test", "app", "-j", "1"], cwd=app, check=True)
    bad_jobs = subprocess.run([cli, "test", "-j", "0"], cwd=app, capture_output=True, text=True)
    assert bad_jobs.returncode != 0
    check_http(app, cli=cli, reload=True, node=node, factory=True)
    if sys.platform.startswith("linux"):
        check_recreated_project(app, cli)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vr-standalone-") as directory:
        run(Path(sys.argv[1]).resolve(), sys.argv[2], Path(directory), *sys.argv[3:])
