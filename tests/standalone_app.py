"""Build the generated starter as an external Meson consumer and exercise it over HTTP."""

from contextlib import closing
from http.client import HTTPConnection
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


def request(port, method, path, expected=200, data=None):
    headers = {} if data is None else {"Content-Type": "application/x-www-form-urlencoded"}
    with closing(HTTPConnection("127.0.0.1", port, timeout=2)) as client:
        client.request(method, path, data, headers)
        response = client.getresponse()
        body = response.read().decode()
        assert response.status == expected, (method, path, response.status, body)
        return body


def check_http(app, env=os.environ, *, cli=None, port=None, title="Bienvenue dans ValaReborn",
               reload=False, counter=True, node=None):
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
        except ConnectionRefusedError:
            pass
        if time.monotonic() >= deadline:
            raise AssertionError("Le changement n’a pas été pris en compte")
        time.sleep(0.1)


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

    broken = wasm_source.replace("age = 41;", 'GLib.Environment.get_variable ("USER");')
    page.write_text(broken, encoding="utf-8")
    line = broken[:broken.index("GLib.")].count("\n") + 1
    wait_for(lambda: f"pages/home.vr:{line}" in log_text(log))
    home = request(port, "GET", "/")
    assert module in home and "<h1>Bienvenue - age: 18</h1>" in home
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

    subprocess.run([meson, "setup", "build", "--wrap-mode=nodownload",
                    "-Dvalareborn:wasi_sysroot=/nonexistent"], cwd=app, check=True)
    subprocess.run([meson, "compile", "-C", "build"], cwd=app, check=True)
    check_http(app, cli=source / "tools" / "valareborn", reload=True, node=node)
    if sys.platform.startswith("linux"):
        check_recreated_project(app, source / "tools" / "valareborn")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vr-standalone-") as directory:
        run(Path(sys.argv[1]).resolve(), sys.argv[2], Path(directory), *sys.argv[3:])
