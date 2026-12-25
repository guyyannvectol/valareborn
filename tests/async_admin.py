"""Real admin requests under a database lock, on SQLite or an empty VR_TEST_ASYNC_POSTGRES."""

import base64
import hashlib
import http.client
import os
import re
import select
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack, contextmanager
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlencode

from admin import Admin, LOGIN, MISSING, PASSWORD, PROJECTS, TAGS, TASKS, csrf, ids, selected, serve


LOGOUT = "/admin/logout/"


@contextmanager
def sql_lock(env, readers_allowed=False, table="vr_sessions"):
    dsn = env.get("VR_DATABASE_URL")
    if not dsn:
        with sqlite3.connect(env["VR_SQLITE"]) as db:
            db.execute("BEGIN IMMEDIATE" if readers_allowed else "BEGIN EXCLUSIVE")
            yield
        return
    command = ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-d", dsn]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as db:
        try:
            mode = "SHARE" if readers_allowed else "ACCESS EXCLUSIVE"
            db.stdin.write(f"BEGIN;\nLOCK TABLE {table} IN {mode} MODE;\nSELECT 'locked';\n")
            db.stdin.flush()
            assert db.stdout.readline().strip() == "locked"
            yield
        finally:
            db.communicate("ROLLBACK;\n", timeout=3)
            assert db.returncode == 0


def session_count(env):
    sql = "SELECT count(*) FROM vr_sessions"
    if env.get("VR_DATABASE_URL"):
        return int(subprocess.check_output(["psql", "-XqAt", "-d", env["VR_DATABASE_URL"], "-c", sql]))
    with sqlite3.connect(env["VR_SQLITE"]) as db:
        return db.execute(sql).fetchone()[0]


def expire_session(env, session):
    digest = hashlib.sha256(session.split("=", 1)[1].encode()).hexdigest()
    sql = f"UPDATE vr_sessions SET expires_at = 0 WHERE token_hash = '{digest}'"
    if env.get("VR_DATABASE_URL"):
        subprocess.run(["psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-d", env["VR_DATABASE_URL"], "-c", sql],
                       check=True)
    else:
        with sqlite3.connect(env["VR_SQLITE"]) as db:
            assert db.execute(sql).rowcount == 1


def connect(port):
    return socket.create_connection(("localhost", port), timeout=1)


def send_request(sock, port, path, cookie, form=None):
    headers = f"Host: localhost:{port}\r\nOrigin: http://localhost:{port}\r\nCookie: {cookie}\r\n"
    if form is None:
        request = f"GET {path} HTTP/1.1\r\n{headers}\r\n".encode()
    else:
        body = urlencode(form).encode()
        request = (f"POST {path} HTTP/1.1\r\n{headers}"
                   "Content-Type: application/x-www-form-urlencoded\r\n"
                   f"Content-Length: {len(body)}\r\n\r\n").encode() + body
    sock.sendall(request)


def cookie(admin, name):
    jar = next(handler.cookiejar for handler in admin.opener.handlers if hasattr(handler, "cookiejar"))
    return next(f"{entry.name}={entry.value}" for entry in jar if entry.name == name)


def expect_status(sock, status, *, location=None, cleared_cookie=None, content_type=None):
    with http.client.HTTPResponse(sock) as response:
        response.begin()
        assert response.status == status, (response.status, status)
        if status == 503:
            assert response.getheader("Retry-After") == "1"
        if content_type is not None:
            assert response.getheader("Content-Type") == content_type
        if location is not None:
            assert response.getheader("Location") == location
        if cleared_cookie is not None:
            header = response.getheader("Set-Cookie", "")
            assert header.startswith(f"{cleared_cookie}=;") and "Max-Age=0" in header
        return response.read().decode()


class RetryForm(HTMLParser):
    def __init__(self, path, html):
        super().__init__()
        self.path = path
        self.fields = {}
        self.in_form = False
        self.feed(html)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "form":
            assert attrs == {"method": "post", "action": self.path}
            self.in_form = True
        if self.in_form and tag == "input" and attrs.get("type") == "hidden":
            assert attrs["name"] not in self.fields
            self.fields[attrs["name"]] = attrs["value"]

    def handle_endtag(self, tag):
        if tag == "form":
            self.in_form = False


def expect_waiting(sock):
    assert not select.select([sock], [], [], 0.1)[0], "Réponse avant libération du verrou SQL"


@contextmanager
def websocket(admin, port, path, cookie=""):
    key = base64.b64encode(os.urandom(16)).decode()
    with connect(port) as sock, sock.makefile("rb") as stream:
        sock.sendall((f"GET {path} HTTP/1.1\r\nHost: localhost:{port}\r\n"
                      f"Origin: {admin.origin}\r\nCookie: {cookie}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n"
                      f"Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\n\r\n").encode())
        assert stream.readline().startswith(b"HTTP/1.1 101 ")
        for line in stream:
            if line == b"\r\n":
                break
        else:
            raise AssertionError("Réponse WebSocket incomplète")
        yield sock, stream


@contextmanager
def render_socket(admin, port):
    html = admin.request("/sans-prerendu/")
    ticket = re.search(r'data-vr-ticket="([^"]+)"', html)[1]
    component = re.search(r'data-vr-component="(\d+)" data-vr-mode="server"', html)[1]
    with websocket(admin, port, f"/_vr/socket?{ticket}") as (sock, stream):
        yield sock, stream, component


def send_text(sock, payload):
    assert len(payload) < 126
    mask = os.urandom(4)
    sock.sendall(bytes([0x81, 0x80 | len(payload)]) + mask
                 + bytes(byte ^ mask[i % 4] for i, byte in enumerate(payload)))


def receive_text(stream):
    opcode, length = stream.read(2)
    assert opcode == 0x81 and length <= 126
    if length == 126:
        length = int.from_bytes(stream.read(2), "big")
    return stream.read(length)


def check_packing(admin, port):
    html = admin.request("/preparation/")
    ticket = re.search(r'data-vr-ticket="([^"]+)"', html)[1]
    parent, notebooks, pens = re.findall(r'data-vr-component="(\d+)" data-vr-mode="server"', html)
    assert "0 / 5 — En cours" in html
    with websocket(admin, port, f"/_vr/socket?{ticket}") as (sock, stream):
        def click(line, event, count, total):
            send_text(sock, f"{line}:{event}".encode())
            view = receive_text(stream).decode()
            assert view.startswith(line + "\n") and f"<output>{count}</output>" in view
            if total is not None:
                summary = receive_text(stream).decode()
                status = "Prête" if total == 5 else "En cours"
                assert summary.startswith(parent + "\n") and f"{total} / 5 — {status}" in summary

        click(notebooks, 2, "0 / 3", None)
        click(notebooks, 1, "1 / 3", 1)
        click(pens, 1, "1 / 2", 2)
        click(pens, 1, "2 / 2", 3)
        click(pens, 1, "2 / 2", None)
        click(notebooks, 1, "2 / 3", 4)
        click(notebooks, 1, "3 / 3", 5)
        click(pens, 2, "1 / 2", 4)
        assert "0 / 5 — En cours" in admin.request("/preparation/")


def increment(circuit):
    sock, stream, component = circuit
    send_text(sock, f"{component}:1".encode())
    assert b"<output data-vr-state>1</output>" in receive_text(stream)


def check_model_writes(env, port, admin, editor, project, tag):
    task, = ids(admin.request(TASKS))
    fields = {"field_title": "Tâche modifiée", "field_done": "1", "field_project_id": project}
    change = {"id": task, **fields, "related": "1", f"related_{tag}": "1"}
    session = cookie(admin, "vr_session")
    expiring = Admin(port)
    expiring.login("admin")
    expiring_cookie = cookie(expiring, "vr_session")
    draft = {**fields, "action": "create", "field_title": 'Brouillon & <texte> "équipe"',
             "related": "1", f"related_{tag}": "1"}
    with connect(port) as running, connect(port) as waiting, render_socket(admin, port) as circuit:
        with sql_lock(env, readers_allowed=True, table="tasks"):
            Admin(port).request(TASKS, 303, {"action": "update", **change}, location=LOGIN)
            denied = editor.request(TASKS, 403, {"action": "update", "csrf": editor.token, **change})
            assert "Accès refusé" in denied
            admin.submit(TASKS, "update", 403, **change, csrf="incorrect")
            admin.request(TASKS, 403, {"action": "update", "csrf": admin.token, **change},
                          headers={"Origin": "https://example.invalid"})

            send_request(running, port, TASKS, session, {"action": "update", "csrf": admin.token, **change})
            expect_waiting(running)
            send_request(waiting, port, TASKS, session)
            expect_waiting(waiting)
            retries = []
            for client, client_cookie in ((admin, session), (expiring, expiring_cookie)):
                with connect(port) as overflow:
                    original = {**draft, "csrf": client.token}
                    send_request(overflow, port, TASKS, client_cookie, original)
                    html = expect_status(overflow, 503, content_type="text/html; charset=utf-8")
                    assert "Aucune modification" in html and ">Réessayer</button>" in html
                    retry = RetryForm(TASKS, html).fields
                    assert retry == original
                    retries.append(retry)
            assert "ValaReborn" in admin.request("/a-propos/")
            increment(circuit)
            expect_waiting(running)
        expect_status(running, 303, location=TASKS)
        html = expect_status(waiting, 200)
        assert ids(html) == [task] and "Tâche modifiée" in html and "Brouillon" not in html

    retry, expired_retry = retries
    expire_session(env, expiring_cookie)
    time.sleep(1)  # Retry-After from the 503.
    expiring.request(TASKS, 303, expired_retry, location=LOGIN)
    admin.request(TASKS, 403, {**retry, "csrf": "incorrect"})
    admin.request(TASKS, 403, retry, headers={"Origin": "https://example.invalid"})
    assert "Accès refusé" in editor.request(TASKS, 403, {**retry, "csrf": editor.token})
    assert ids(admin.request(TASKS)) == [task]
    admin.request(TASKS, 303, retry, location=TASKS)
    html = admin.request(TASKS)
    created, original = ids(html)
    assert original == task and "Brouillon &amp; &lt;texte&gt; &quot;équipe&quot;" in html
    assert selected(html, created) == {tag}
    admin.submit(TASKS, "delete", id=created)

    invalid_form = {**change, "field_done": "invalide", "field_title": "Brouillon <texte>"}
    html = admin.request(TASKS, 400, {"action": "create", "csrf": admin.token, **invalid_form})
    assert 'role="alert"' in html and "Brouillon &lt;texte&gt;" in html and "Projet verrou" in html
    assert f'name="related_{tag}" value="1" checked' in html
    admin.submit(TASKS, "update", 404, **{**change, "id": MISSING})
    admin.submit(TASKS, "delete", 404, id=MISSING)

    # The missing target fails after the row is written and the old links are removed.
    invalid = {**fields, "field_title": "Écriture incomplète", "related": "1", f"related_{MISSING}": "1"}
    admin.submit(TASKS, "create", 409, **invalid)
    admin.submit(TASKS, "update", 409, id=task, **invalid)
    html = admin.request(TASKS)
    assert ids(html) == [task] and "Tâche modifiée" in html and "Écriture incomplète" not in html
    assert selected(html, task) == {tag}
    admin.submit(TASKS, "update", **{**change, "field_title": "Tâche verrou"})


def check_logout(env, port, admin):
    session = cookie(admin, "vr_session")
    with connect(port) as logout:
        with sql_lock(env, readers_allowed=True):
            admin.request(LOGOUT, 403, {"csrf": "incorrect"})
            send_request(logout, port, LOGOUT, session, {"csrf": admin.token})
            expect_waiting(logout)
            assert "ValaReborn" in admin.request("/a-propos/")
        expect_status(logout, 303, location=LOGIN, cleared_cookie="vr_session")
    # The raw response did not update the cookie jar; the old token is invalid in SQL.
    admin.request(TASKS, 303, location=LOGIN)


def run(binary, env, port):
    subprocess.run([binary, "account", "bootstrap", "admin"], env=env, check=True,
                   input=PASSWORD + "\n", text=True, stdout=subprocess.DEVNULL)
    subprocess.run([binary, "account", "create", "editor"], env=env, check=True,
                   input=PASSWORD + "\n", text=True, stdout=subprocess.DEVNULL)
    subprocess.run([binary, "account", "grant", "editor", "tasks.view"], env=env, check=True,
                   stdout=subprocess.DEVNULL)
    admin, visitor = Admin(port), Admin(port)
    with serve(binary, env, admin):
        check_packing(visitor, port)
        token = csrf(visitor.request(LOGIN))
        credentials = {"username": "admin", "password": PASSWORD, "csrf": token}
        visitor.request(LOGIN, 403, {**credentials, "csrf": "incorrect"})
        visitor.request(LOGIN, 401, {**credentials, "password": "incorrect"})
        admin.login("admin")
        admin.request(LOGIN, 303)
        admin.submit(PROJECTS, "create", field_title="Projet verrou")
        project, = ids(admin.request(PROJECTS))
        admin.submit(TAGS, "create", field_name="Étiquette verrou")
        tag, = ids(admin.request(TAGS))
        admin.submit(TASKS, "create", field_title="Tâche verrou", field_done="0", field_project_id=project,
                     related="1", **{f"related_{tag}": "1"})
        session = cookie(admin, "vr_session")
        login_cookie = cookie(visitor, "vr_login_csrf")
        with render_socket(admin, port) as circuit, ExitStack() as clients:
            running, waiting, replacement = [clients.enter_context(connect(port)) for _ in range(3)]
            with sql_lock(env):
                send_request(running, port, TASKS, session)
                expect_waiting(running)
                send_request(waiting, port, LOGIN, login_cookie, credentials)
                expect_waiting(waiting)
                with connect(port) as overflow:
                    send_request(overflow, port, TASKS, session)
                    assert expect_status(overflow, 503, content_type="text/plain; charset=utf-8") == "Serveur occupé"

                # Both responses arrive before the SQL lock is released.
                assert "ValaReborn" in admin.request("/a-propos/")
                increment(circuit)

                # Keep the TCP read side open to assert that no response is sent on either request.
                for abandoned in (waiting, running):
                    abandoned.shutdown(socket.SHUT_WR)
                    assert abandoned.recv(1) == b""
                send_request(replacement, port, TASKS, session)
                expect_waiting(replacement)
                with connect(port) as overflow:
                    send_request(overflow, port, TASKS, session)
                    expect_status(overflow, 503)
            html = expect_status(replacement, 200)
            assert "Tâche verrou" in html and "Projet verrou" in html and "Étiquette verrou" in html
        assert session_count(env) == 1, "La connexion annulée en file a créé une session"
        editor = Admin(port)
        editor.login("editor")
        check_model_writes(env, port, admin, editor, project, tag)
        check_logout(env, port, admin)
        visitor.login("admin")

    # A second worker can read the tasks while a login's session write is blocked.
    other = Admin(port)
    with serve(binary, {**env, "VR_DB_WORKERS": "2"}, visitor):
        token = csrf(other.request(LOGIN))
        credentials = {"username": "admin", "password": PASSWORD, "csrf": token}
        with connect(port) as login:
            with sql_lock(env, readers_allowed=True):
                send_request(login, port, LOGIN, cookie(other, "vr_login_csrf"), credentials)
                expect_waiting(login)
                assert "Tâche verrou" in visitor.request(TASKS)
                expect_waiting(login)
            expect_status(login, 303)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(f"Usage : {sys.argv[0]} DEMO")
    with tempfile.TemporaryDirectory() as directory, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.close()
        env = {**os.environ, "PORT": str(port), "VR_SQLITE": str(Path(directory) / "demo.sqlite"),
               "VR_DB_WORKERS": "1", "VR_DB_QUEUE": "1",
               "VR_DATABASE_URL": os.environ.get("VR_TEST_ASYNC_POSTGRES", "")}
        for variable in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
            env.pop(variable, None)
        run(Path(sys.argv[1]).resolve(), env, port)
    print("Admin, verrou SQL, WebSocket, saturation et déconnexion : OK")
