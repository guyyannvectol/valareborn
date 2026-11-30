"""Build the generated starter as an external Meson consumer and exercise it over HTTP."""

from contextlib import closing
from http.client import HTTPConnection
import os
from pathlib import Path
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


def check_http(app, env=os.environ, *, cli=None, port=None, title="Bienvenue dans ValaReborn"):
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
            if cli:
                # The address is visible while the server is running, even on a pipe.
                log.seek(0)
                assert f"http://127.0.0.1:{port}/" in log.read().splitlines()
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


def run(source, meson, directory):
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
    for name in ("VERSION", "meson.build", "meson_options.txt", "web/runtime.xml", "web/runtime.js", "web/style.css"):
        shutil.copyfile(source / name, framework / name)
    shutil.copytree(source / "src", framework / "src")

    subprocess.run([meson, "setup", "build", "--wrap-mode=nodownload",
                    "-Dvalareborn:wasi_sysroot=/nonexistent"], cwd=app, check=True)
    subprocess.run([meson, "compile", "-C", "build"], cwd=app, check=True)
    check_http(app)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="vr-standalone-") as directory:
        run(Path(sys.argv[1]).resolve(), sys.argv[2], Path(directory))
