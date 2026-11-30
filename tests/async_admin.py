"""Real admin requests under a database lock, on SQLite or an empty VR_TEST_ASYNC_POSTGRES."""

import base64
import http.client
import os
import re
import select
import socket
import sqlite3
import subprocess
import sys
import tempfile
from contextlib import ExitStack, contextmanager
from pathlib import Path
from urllib.parse import urlencode

from admin import Admin, LOGIN, PASSWORD, PROJECTS, TAGS, TASKS, csrf, ids, serve


@contextmanager
def sql_lock(env, readers_allowed=False):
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
            db.stdin.write(f"BEGIN;\nLOCK TABLE vr_sessions IN {mode} MODE;\nSELECT 'locked';\n")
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


def expect_status(sock, status):
    with http.client.HTTPResponse(sock) as response:
        response.begin()
        assert response.status == status, (response.status, status)
        if status == 503:
            assert response.getheader("Retry-After") == "1"
        return response.read().decode()


def expect_waiting(sock):
    assert not select.select([sock], [], [], 0.1)[0], "Réponse avant libération du verrou SQL"


@contextmanager
def websocket(admin, port, path):
    key = base64.b64encode(os.urandom(16)).decode()
    with connect(port) as sock, sock.makefile("rb") as stream:
        sock.sendall((f"GET {path} HTTP/1.1\r\nHost: localhost:{port}\r\n"
                      f"Origin: {admin.origin}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n"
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
    assert opcode == 0x81 and length < 126
    return stream.read(length)


def increment(circuit):
    sock, stream, component = circuit
    send_text(sock, f"{component}:1".encode())
    assert b"<output data-vr-state>1</output>" in receive_text(stream)


def run(binary, env, port):
    subprocess.run([binary, "account", "bootstrap", "admin"], env=env, check=True,
                   input=PASSWORD + "\n", text=True, stdout=subprocess.DEVNULL)
    admin, visitor = Admin(port), Admin(port)
    with serve(binary, env, admin):
        token = csrf(visitor.request(LOGIN))
        credentials = {"username": "admin", "password": PASSWORD, "csrf": token}
        visitor.request(LOGIN, 403, {**credentials, "csrf": "incorrect"})
        visitor.request(LOGIN, 401, {**credentials, "password": "incorrect"})
        admin.login("admin")
        admin.request(LOGIN, 303)
        admin.submit(PROJECTS, "create", field_name="Projet verrou")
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
                    expect_status(overflow, 503)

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
        admin.request("/admin/logout/", 303, {"csrf": admin.token})
        admin.request(TASKS, 303)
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
