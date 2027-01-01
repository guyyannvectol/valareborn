"""Exercise the reference application over HTTP, using SQLite or PostgreSQL."""

import hashlib
import json
import os
import re
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request

from admin import Admin as Browser, csrf
from async_admin import expect_waiting, receive_text, send_text, sql_lock, websocket


EMAIL = "camille@example.test"
PASSWORD = "mot de passe initial"
NEW_PASSWORD = "autre mot de passe"


def private_socket(client, port, ticket):
    request = Request(client.origin + "/_vr/socket")
    for handler in client.opener.handlers:
        if hasattr(handler, "cookiejar"):
            handler.cookiejar.add_cookie_header(request)
    return websocket(client, port, "/_vr/socket?" + ticket, request.get_header("Cookie", ""))


def ticket_of(html):
    return re.search(r'data-vr-ticket="(p\.v1\.[^"]+)"', html)[1]


def confirmed(stream, notebooks, pens, conflict=False):
    views = dict(receive_text(stream).decode().split("\n", 1) for _ in range(3))
    state = "Prête" if notebooks + pens == 5 else "En cours"
    assert f"{notebooks + pens} / 5 — {state}" in views["2"], views
    assert f"{notebooks} / 3" in views["3"] and f"{pens} / 2" in views["4"]
    ready = receive_text(stream).splitlines()
    assert ready[0] == b"ready" and len(ready[1]) == 64
    assert ready[2:] == ([b"conflict"] if conflict else [])
    return ready[1]


def closed(stream, code=1008):
    opcode, length = stream.read(2)
    assert opcode == 0x88 and int.from_bytes(stream.read(length)[:2], "big") == code


def sql(work, statement):
    if "VR_ACCOUNTS_POSTGRES" in os.environ:
        subprocess.run(["psql", "-Xq", "-v", "ON_ERROR_STOP=1", "-d", os.environ["VR_ACCOUNTS_POSTGRES"],
                        "-c", statement], check=True)
    else:
        with sqlite3.connect(work / "accounts.sqlite3") as db:
            db.execute(statement)


def check_private(port, work, browser, second, other):
    ticket = ticket_of(browser.request("/member/"))
    for visitor in (Browser(port), second, other):
        with private_socket(visitor, port, ticket) as (_, stream):
            closed(stream)
    with (private_socket(browser, port, ticket) as (first, a),
          private_socket(browser, port, ticket) as (last, b)):
        key = confirmed(a, 3, 2)
        old = confirmed(b, 3, 2)
        env = {"VR_SQLITE": work / "accounts.sqlite3", "VR_DATABASE_URL": os.getenv("VR_ACCOUNTS_POSTGRES")}
        with sql_lock(env, table="packing_orders"):
            send_text(first, key + b":3:2")
            expect_waiting(first)
            browser.request("/")
        next_key = confirmed(a, 2, 2)
        send_text(last, old + b":4:2")
        retry = confirmed(b, 2, 2, conflict=True)
        send_text(last, retry + b":4:2")
        retry = confirmed(b, 2, 1)
        send_text(first, key + b":3:2")
        closed(a)
        send_text(last, retry + b":4:1")
        retry = confirmed(b, 2, 2)
        send_text(last, retry + b":3:1")
        confirmed(b, 3, 2)
    with private_socket(browser, port, ticket) as (sock, stream):
        confirmed(stream, 3, 2)
        send_text(sock, next_key + b":3:2")
        closed(stream)
    assert 'name="revision" value="6"' in browser.request("/member/")
    assert 'name="revision" value="0"' in other.request("/member/")
    with private_socket(browser, port, ticket) as (sock, stream):
        key = confirmed(stream, 3, 2)
        sql(work, "ALTER TABLE packing_orders RENAME TO unavailable_orders")
        try:
            send_text(sock, key + b":3:2")
            closed(stream, 1011)
        finally:
            sql(work, "ALTER TABLE unavailable_orders RENAME TO packing_orders")
    with private_socket(browser, port, ticket) as (_, stream):
        confirmed(stream, 3, 2)


def exercise(port, output, mail):
    browser = Browser(port)
    browser.request("/member/", 303, location="/")
    browser.request("/logout/", 405)
    with browser.opener.open(browser.origin + "/") as response:
        assert response.headers["Cache-Control"] == "no-store"
        assert "HttpOnly; SameSite=Lax" in response.headers["Set-Cookie"]
        token = csrf(response.read().decode())

    def submit(client, path, status=200, location=None, **fields):
        return client.request(path, status, {"csrf": csrf(client.request("/")), **fields}, location=location)

    def delivered(purpose, address=EMAIL):
        subject = {"verification": "Verification de votre adresse", "reset": "Reinitialisation du mot de passe"}
        until = time.monotonic() + 5
        while time.monotonic() < until:
            if mail.exists():
                entries = re.findall(
                    rf"^To: <{re.escape(address)}>\nSubject: {subject[purpose]}\n(?:[^\n]*\n){{6}}([0-9a-f]{{64}})$",
                    mail.read_text(), re.MULTILINE,
                )
                if entries:
                    code, = entries
                    assert code not in output.read_text()
                    return code
            time.sleep(.025)
        raise AssertionError(f"Code de {purpose} non accepté par le relais")

    browser.request("/register/", 403, {"email": EMAIL, "password": PASSWORD})
    browser.request("/register/", 403, {"csrf": token, "email": EMAIL, "password": PASSWORD},
                    headers={"Origin": "https://example.invalid"})
    submit(browser, "/register/", 400, email=EMAIL, password="court")
    submit(browser, "/register/", email=EMAIL.upper(), password=PASSWORD)
    submit(browser, "/register/", email=EMAIL, password="ce mot de passe ne remplace rien")
    submit(browser, "/login/", 401, email=EMAIL, password="ce mot de passe ne remplace rien")
    submit(browser, "/login/", 303, "/member/", email=EMAIL, password=PASSWORD)
    assert "Vérifier votre adresse" in browser.request("/member/")
    order = "/member/order/"
    quantities = dict(revision="0", notebooks="3", pens="2")
    submit(browser, order, 403, **quantities)

    missing = submit(browser, "/request-reset/", email="missing@example.test")
    assert submit(browser, "/request-reset/", email=EMAIL) == missing
    assert not mail.exists()
    submit(browser, "/request-verification/")
    verification = delivered("verification")
    submit(browser, "/request-verification/")  # cooldown preserves the code already delivered
    assert delivered("verification") == verification

    other = Browser(port)
    submit(other, "/register/", email="other@example.test", password=PASSWORD)
    submit(other, "/login/", 303, "/member/", email="other@example.test", password=PASSWORD)
    submit(other, "/verify/", 400, code=verification)
    submit(browser, "/verify/", 303, "/member/", code=verification)
    assert "Espace privé" in browser.request("/member/")

    second_session = Browser(port)
    submit(second_session, "/login/", 303, "/member/", email=EMAIL, password=PASSWORD)
    assert "Espace privé" in second_session.request("/member/")
    browser.request(order, 403, quantities)
    submit(browser, order, 400, revision="0", notebooks="4", pens="2")

    def save_once(client):
        body = urlencode({"csrf": csrf(client.request("/member/")), **quantities})
        request = Request(client.origin + order, body.encode(), {"Origin": client.origin})
        try:
            response = client.opener.open(request, timeout=5)
        except HTTPError as error:
            response = error
        with response:
            if response.code == 409:
                assert "Commande déjà modifiée" in response.read().decode()
            return response.code

    for version in ("0", "1"):
        quantities["revision"] = version
        with ThreadPoolExecutor(max_workers=2) as pool:
            statuses = sorted(pool.map(save_once, (browser, second_session)))
            assert statuses == [303, 409], statuses
    saved = second_session.request("/member/")
    assert 'name="revision" value="2"' in saved and "Dernier enregistrement : Prête" in saved
    submit(other, "/request-verification/")
    submit(other, "/verify/", 303, "/member/", code=delivered("verification", "other@example.test"))
    assert 'name="revision" value="0"' in other.request("/member/")
    submit(other, order, 409, revision="2", notebooks="0", pens="0", owner_email=EMAIL)
    assert 'name="revision" value="2"' in browser.request("/member/")
    check_private(port, output.parent, browser, second_session, other)
    assert submit(browser, "/request-reset/", email=EMAIL) == missing
    reset = delivered("reset")
    submit(browser, "/reset/", 400, code=verification, password=NEW_PASSWORD)

    def reset_once(client):
        body = urlencode({"csrf": csrf(client.request("/")), "code": reset, "password": NEW_PASSWORD})
        request = Request(client.origin + "/reset/", body.encode(), {"Origin": client.origin})
        try:
            with client.opener.open(request, timeout=5) as response:
                return response.code
        except HTTPError as error:
            with error:
                return error.code

    ticket = ticket_of(browser.request("/member/"))
    with private_socket(browser, port, ticket) as (sock, stream), ThreadPoolExecutor(max_workers=2) as pool:
        key = confirmed(stream, 3, 2)
        assert sorted(pool.map(reset_once, (browser, second_session))) == [200, 400]
        send_text(sock, key + b":3:2")
        closed(stream)
    with private_socket(browser, port, ticket) as (_, stream):
        closed(stream)
    submit(browser, "/reset/", 400, code=reset, password=PASSWORD)
    browser.request("/member/", 303, location="/")
    second_session.request("/member/", 303, location="/")
    submit(second_session, order, 403, revision="2", notebooks="0", pens="0")
    submit(browser, "/login/", 401, email=EMAIL, password=PASSWORD)
    submit(browser, "/login/", 303, "/member/", email=EMAIL, password=NEW_PASSWORD)
    saved = browser.request("/member/")
    assert EMAIL in saved and "Dernier enregistrement : Prête" in saved
    previous_csrf = csrf(saved)
    with private_socket(browser, port, ticket_of(saved)) as (sock, stream):
        key = confirmed(stream, 3, 2)
        submit(browser, "/logout/", 303, "/")
        send_text(sock, key + b":3:2")
        closed(stream)
    browser.request("/member/", 303, location="/")
    submit(browser, order, 403, revision="2", notebooks="0", pens="0")
    submit(browser, "/login/", 303, "/member/", email=EMAIL, password=NEW_PASSWORD)
    browser.request(order, 403, {"csrf": previous_csrf, "revision": "6", "notebooks": "0", "pens": "0"})

    # Selective session management: list active sessions, revoke one, revoke others, verify isolation & no token leak.
    extra1 = Browser(port)
    extra2 = Browser(port)
    submit(extra1, "/login/", 303, "/member/", email=EMAIL, password=NEW_PASSWORD)
    submit(extra2, "/login/", 303, "/member/", email=EMAIL, password=NEW_PASSWORD)

    sessions_raw = browser.request("/member/sessions/")
    sessions = json.loads(sessions_raw)
    assert len(sessions) == 3, sessions
    assert sum(1 for s in sessions if s["is_current"]) == 1, sessions
    # Ensure neither raw session cookie nor its SHA-256 hash leaks in session metadata.
    for handler in browser.opener.handlers:
        if hasattr(handler, "cookiejar"):
            for cookie in handler.cookiejar:
                if cookie.name == "vr_public_session":
                    assert cookie.value not in sessions_raw
                    assert hashlib.sha256(cookie.value.encode()).hexdigest() not in sessions_raw

    non_current = [s["id"] for s in sessions if not s["is_current"]]
    assert len(non_current) == 2

    # Another user cannot revoke Camille's session.
    other_csrf = csrf(other.request("/member/"))
    other.request("/member/sessions/revoke/", 404, {"csrf": other_csrf, "session_id": non_current[0]})
    assert len(json.loads(browser.request("/member/sessions/"))) == 3

    # Selective revocation of one session.
    member_csrf = csrf(browser.request("/member/"))
    revoked_one = json.loads(browser.request(
        "/member/sessions/revoke/", 200, {"csrf": member_csrf, "session_id": non_current[0]}
    ))
    assert revoked_one == {"revoked": True}, revoked_one
    assert len(json.loads(browser.request("/member/sessions/"))) == 2

    # Revoke all remaining other sessions while preserving current session.
    member_csrf = csrf(browser.request("/member/"))
    revoked_others = json.loads(browser.request(
        "/member/sessions/revoke-others/", 200, {"csrf": member_csrf}
    ))
    assert revoked_others == {"revoked": 1}, revoked_others
    remaining = json.loads(browser.request("/member/sessions/"))
    assert len(remaining) == 1 and remaining[0]["is_current"] is True, remaining
    extra1.request("/member/", 303, location="/")
    extra2.request("/member/", 303, location="/")
    assert "Espace privé" in browser.request("/member/")
    return browser


def exercise_rate_limit(binary, work):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    env = {**os.environ, "PORT": str(port), "VR_ACCOUNTS_RATE_LIMIT": "2"}
    with subprocess.Popen([binary], cwd=work, env=env, stdout=subprocess.DEVNULL) as process:
        try:
            client = Browser(port)
            client.wait(process)
            token = csrf(client.request("/"))
            client.request("/login/", 401, {"csrf": token, "email": EMAIL, "password": "wrong-password-1"})
            client.request("/login/", 401, {"csrf": token, "email": EMAIL, "password": "wrong-password-2"})
            body = urlencode({"csrf": token, "email": EMAIL, "password": "wrong-password-3"}).encode()
            req = Request(client.origin + "/login/", body, {"Origin": client.origin})
            try:
                client.opener.open(req, timeout=5)
                raise AssertionError("Expected HTTP 429 on 3rd login attempt")
            except HTTPError as err:
                assert err.code == 429, err.code
                assert err.headers.get("X-RateLimit-Limit") == "2"
                assert err.headers.get("X-RateLimit-Remaining") == "0"
                assert err.headers.get("Retry-After") is not None
        finally:
            process.terminate()
            process.wait(timeout=5)


def main(binary):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    with tempfile.TemporaryDirectory() as work:
        output = Path(work) / "delivery.txt"
        mail = Path(work) / "mail"
        sendmail = Path(work) / "sendmail"
        sendmail.write_text('#!/bin/sh\n[ "$1" = -i ] && [ "$2" = -t ] || exit 1\ncat >> mail\n')
        sendmail.chmod(0o700)
        env = {**os.environ, "PORT": str(port), "VR_ACCOUNTS_SENDMAIL": str(sendmail),
               "VR_ACCOUNTS_MAIL_FROM": "accounts@example.test"}
        session = None
        for _ in range(2):
            with output.open("a") as delivery, subprocess.Popen(
                [binary], cwd=work, env=env, stdout=delivery
            ) as process:
                try:
                    Browser(port).wait(process)
                    if session is None:
                        session = exercise(port, output, mail)
                        ticket = ticket_of(session.request("/member/"))
                        with socket.socket() as sock:
                            sock.bind(("127.0.0.1", 0))
                            peer = sock.getsockname()[1]
                        with subprocess.Popen([binary], cwd=work, stdout=delivery,
                                              env={**env, "PORT": str(peer)}) as replica:
                            try:
                                Browser(peer).wait(replica)
                                session.origin = f"http://localhost:{peer}"
                                with private_socket(session, peer, ticket) as (ws, stream):
                                    key = confirmed(stream, 3, 2)
                                    send_text(ws, key + b":4:2")
                                    confirmed(stream, 3, 1)
                                session.origin = f"http://localhost:{port}"
                                with private_socket(session, port, ticket) as (ws, stream):
                                    key = confirmed(stream, 3, 1)
                                    send_text(ws, key + b":4:1")
                                    confirmed(stream, 3, 2)
                            finally:
                                replica.terminate()
                                replica.wait(timeout=5)
                    else:
                        saved = session.request("/member/")
                        assert 'name="revision" value="8"' in saved and "Dernier enregistrement : Prête" in saved
                        with private_socket(session, port, ticket) as (sock, stream):
                            key = confirmed(stream, 3, 2)
                            sql(Path(work), "UPDATE vr_public_sessions SET expires_at = 0")
                            send_text(sock, key + b":4:2")
                            closed(stream)
                        if os.getenv("VR_ACCOUNTS_BROWSER"):
                            subprocess.run(["node", Path(__file__).with_name("accounts.cjs"),
                                            session.origin, EMAIL, NEW_PASSWORD], check=True, timeout=45)
                finally:
                    process.terminate()
                    process.wait(timeout=5)
        exercise_rate_limit(binary, work)


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
