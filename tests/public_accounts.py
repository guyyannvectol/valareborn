"""Exercise the reference application over HTTP, using SQLite or PostgreSQL."""

import os
import re
import socket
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


EMAIL = "camille@example.test"
PASSWORD = "mot de passe initial"
NEW_PASSWORD = "autre mot de passe"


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

    with ThreadPoolExecutor(max_workers=2) as pool:
        assert sorted(pool.map(reset_once, (browser, second_session))) == [200, 400]
    submit(browser, "/reset/", 400, code=reset, password=PASSWORD)
    browser.request("/member/", 303, location="/")
    second_session.request("/member/", 303, location="/")
    submit(second_session, order, 403, revision="2", notebooks="0", pens="0")
    submit(browser, "/login/", 401, email=EMAIL, password=PASSWORD)
    submit(browser, "/login/", 303, "/member/", email=EMAIL, password=NEW_PASSWORD)
    saved = browser.request("/member/")
    assert EMAIL in saved and "Dernier enregistrement : Prête" in saved
    submit(browser, "/logout/", 303, "/")
    browser.request("/member/", 303, location="/")
    submit(browser, order, 403, revision="2", notebooks="0", pens="0")
    submit(browser, "/login/", 303, "/member/", email=EMAIL, password=NEW_PASSWORD)
    return browser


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
                    else:
                        saved = session.request("/member/")
                        assert 'name="revision" value="2"' in saved and "Dernier enregistrement : Prête" in saved
                finally:
                    process.terminate()
                    process.wait(timeout=5)


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
