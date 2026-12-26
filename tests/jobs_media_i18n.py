"""Exercise durable after-commit jobs, private media storage with AccessPolicy, and i18n (.vr + HTTP)."""

import json
import os
import re
import socket
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request

from admin import Admin, PASSWORD, PROJECTS, TASKS, ids, serve
from async_admin import receive_text, send_text, websocket
from authz_bulk import session_bearer


def multipart_body(field_name, filename, content_type, payload):
    boundary = "----ValaRebornMediaBoundary7e2a"
    body = (
        f"--{boundary}\r\n"
        f'Content-Disposition: form-data; name="{field_name}"; filename="{filename}"\r\n'
        f"Content-Type: {content_type}\r\n\r\n"
    ).encode("utf-8") + payload + f"\r\n--{boundary}--\r\n".encode("utf-8")
    return boundary, body


def raw_request(client, path, method="GET", expected=200, data=None, headers=None):
    req = Request(
        client.origin + path,
        data=data,
        headers={"Origin": client.origin, **(headers or {})},
        method=method,
    )
    try:
        resp = client.opener.open(req, timeout=5)
    except HTTPError as error:
        resp = error
    with resp:
        body = resp.read()
        assert resp.code == expected, (method, path, resp.code, expected, body[:300])
        return resp.headers, body


def run(binary, env, port, media_dir):
    def account(*args, password=False):
        subprocess.run(
            [binary, "account", *args],
            env=env,
            check=True,
            input=PASSWORD + "\n" if password else "",
            text=True,
            stdout=subprocess.DEVNULL,
        )

    account("bootstrap", "admin", password=True)
    account("create", "alice", password=True)
    account("create", "bob", password=True)
    for user in ("alice", "bob"):
        for perm in ("tasks.view", "tasks.update", "media.view", "media.upload", "media.download", "media.delete"):
            account("grant", user, perm)

    admin = Admin(port)
    alice = Admin(port)
    bob = Admin(port)
    anon = Admin(port)

    with serve(binary, env, admin):
        admin.login("admin")
        admin.submit(PROJECTS, "create", field_title="alice")
        proj_alice, = ids(admin.request(PROJECTS))
        admin.submit(PROJECTS, "create", field_title="bob")
        proj_bob, _ = ids(admin.request(PROJECTS))

        admin.submit(TASKS, "create", field_title="Commande Alice", field_done="0", field_project_id=proj_alice)
        admin.submit(TASKS, "create", field_title="Commande Bob", field_done="0", field_project_id=proj_bob)
        bob_task, alice_task = ids(admin.request(TASKS))

        alice.login("alice")
        bob.login("bob")
        alice_headers = session_bearer(alice)
        bob_headers = session_bearer(bob)

        # 1. Durable confirmation job after commit, idempotent enqueue, worker drain and Prometheus metrics.
        raw_request(anon, f"/api/politique/taches/{alice_task}/confirmer/", "POST", 401, b"")
        raw_request(alice, f"/api/politique/taches/{bob_task}/confirmer/", "POST", 403, b"", alice_headers)

        _, created_body = raw_request(
            alice, f"/api/politique/taches/{alice_task}/confirmer/", "POST", 201, b"", alice_headers
        )
        created = json.loads(created_body.decode())
        assert created["job_id"] > 0 and created["deduplicated"] is False

        # Repeating confirmation with same idempotency key deduplicates cleanly.
        _, dup_body = raw_request(
            alice, f"/api/politique/taches/{alice_task}/confirmer/", "POST", 200, b"", alice_headers
        )
        dup = json.loads(dup_body.decode())
        assert dup["job_id"] == created["job_id"] and dup["deduplicated"] is True

        # Before drain: task is done (committed in same transaction), note is still null.
        _, before_drain = raw_request(alice, f"/api/politique/taches/{alice_task}/", "GET", 200, None, alice_headers)
        before_data = json.loads(before_drain.decode())
        assert before_data["done"] is True and before_data["notes"] is None

        # Drain worker queue -> confirmation job runs once and updates notes.
        _, drain_body = raw_request(alice, "/api/politique/jobs/drain/", "POST", 200, b"", alice_headers)
        assert json.loads(drain_body.decode()) == {"processed": 1}
        _, drain_again = raw_request(alice, "/api/politique/jobs/drain/", "POST", 200, b"", alice_headers)
        assert json.loads(drain_again.decode()) == {"processed": 0}

        _, after_drain = raw_request(alice, f"/api/politique/taches/{alice_task}/", "GET", 200, None, alice_headers)
        after_data = json.loads(after_drain.decode())
        assert after_data["notes"] == "Confirmation envoyée à alice"

        _, metrics_body = raw_request(anon, "/_demo/job-metrics", "GET", 200)
        metrics_text = metrics_body.decode()
        assert 'vr_jobs_claimed_total{worker="demo-worker"} 1' in metrics_text
        assert 'vr_jobs_succeeded_total{worker="demo-worker"} 1' in metrics_text
        assert 'vr_jobs_queue_size{status="succeeded"} 1' in metrics_text

        # 2. Private receipt media with shared AccessPolicy, MIME/size checks and atomic deletion.
        raw_request(anon, "/api/politique/justificatifs/", "GET", 401)

        pdf_payload = b"%PDF-1.4\n1 0 obj <<>> endobj\nJustificatif Alice 2026\n"
        boundary, body = multipart_body("file", "../../facture_2026.pdf", "application/pdf", pdf_payload)
        _, up_body = raw_request(
            alice,
            "/api/politique/justificatifs/",
            "POST",
            201,
            body,
            {**alice_headers, "Content-Type": f"multipart/form-data; boundary={boundary}"},
        )
        uploaded = json.loads(up_body.decode())
        media_id = uploaded["id"]
        assert uploaded["original_name"] == "facture_2026.pdf"
        assert uploaded["content_type"] == "application/pdf"
        assert uploaded["size_bytes"] == len(pdf_payload)

        # Reject spoofed HTML claiming application/pdf.
        boundary, bad_body = multipart_body("file", "spoof.pdf", "application/pdf", b"<html><script>1</script></html>")
        raw_request(
            alice,
            "/api/politique/justificatifs/",
            "POST",
            415,
            bad_body,
            {**alice_headers, "Content-Type": f"multipart/form-data; boundary={boundary}"},
        )

        # Alice lists & downloads her private receipt with hardened headers.
        _, alice_list = raw_request(alice, "/api/politique/justificatifs/", "GET", 200, None, alice_headers)
        assert [item["id"] for item in json.loads(alice_list.decode())] == [media_id]

        dl_headers, dl_bytes = raw_request(
            alice, f"/api/politique/justificatifs/{media_id}/", "GET", 200, None, alice_headers
        )
        assert dl_bytes == pdf_payload
        assert dl_headers["Content-Type"] == "application/pdf"
        assert "no-store" in dl_headers["Cache-Control"]
        assert dl_headers["X-Content-Type-Options"] == "nosniff"
        assert "sandbox" in dl_headers["Content-Security-Policy"]
        assert 'attachment; filename="facture_2026.pdf"' in dl_headers["Content-Disposition"]

        # Anonymous & cross-tenant access denied.
        raw_request(anon, f"/api/politique/justificatifs/{media_id}/", "GET", 401)
        raw_request(anon, f"/api/politique/justificatifs/{media_id}/", "DELETE", 401)
        _, bob_list = raw_request(bob, "/api/politique/justificatifs/", "GET", 200, None, bob_headers)
        assert json.loads(bob_list.decode()) == []
        raw_request(bob, f"/api/politique/justificatifs/{media_id}/", "GET", 403, None, bob_headers)
        raw_request(bob, f"/api/politique/justificatifs/{media_id}/", "DELETE", 403, None, bob_headers)

        # Alice deletes her receipt -> removed from SQL and filesystem.
        raw_request(alice, f"/api/politique/justificatifs/{media_id}/", "DELETE", 204, None, alice_headers)
        raw_request(alice, f"/api/politique/justificatifs/{media_id}/", "GET", 404, None, alice_headers)
        remaining_files = [p for p in Path(media_dir).rglob("*") if p.is_file()]
        assert remaining_files == [], remaining_files

        # 3. Internationalization: Accept-Language, explicit ?lang=, plurals and interactive .vr component.
        fr_headers, fr_body = raw_request(
            anon, "/i18n/?count=0&name=Lina", "GET", 200, None, {"Accept-Language": "fr-FR,fr;q=0.9"}
        )
        fr_html = fr_body.decode()
        assert fr_headers["Content-Language"] == "fr"
        assert "Accept-Language" in fr_headers["Vary"]
        assert '<html lang="fr">' in fr_html
        assert "Suivi multilingue" in fr_html
        assert "Bonjour Lina" in fr_html
        assert "0 article" in fr_html
        assert "26/12/2026" in fr_html

        en_headers, en_body = raw_request(
            anon, "/i18n/?count=0&name=Lina", "GET", 200, None, {"Accept-Language": "en-US,en;q=0.9"}
        )
        en_html = en_body.decode()
        assert en_headers["Content-Language"] == "en"
        assert '<html lang="en">' in en_html
        assert "Multilingual tracker" in en_html
        assert "Hello Lina" in en_html
        assert "0 items" in en_html
        assert "2026-12-26" in en_html

        # Explicit ?lang=en overrides Accept-Language: fr-FR.
        ov_headers, ov_body = raw_request(
            anon, "/i18n/?lang=en&count=1", "GET", 200, None, {"Accept-Language": "fr-FR"}
        )
        ov_html = ov_body.decode()
        assert ov_headers["Content-Language"] == "en"
        assert "1 item" in ov_html
        assert "1,250.50 EUR" in ov_html

        # JSON API route with locale formatting & plurals.
        _, api_fr = raw_request(
            anon, "/api/i18n/resume/?count=1234", "GET", 200, None, {"Accept-Language": "fr"}
        )
        assert json.loads(api_fr.decode()) == {
            "locale": "fr",
            "items": "1234 articles",
            "formatted_count": "1\u202f234",
            "formatted_date": "26/12/2026",
        }
        _, api_en = raw_request(
            anon, "/api/i18n/resume/?count=1234", "GET", 200, None, {"Accept-Language": "en"}
        )
        assert json.loads(api_en.decode()) == {
            "locale": "en",
            "items": "1234 items",
            "formatted_count": "1,234",
            "formatted_date": "2026-12-26",
        }

        # Interactive .vr component over WebSocket: increment 0->1->2 in French, then switch to English.
        ticket = re.search(r'data-vr-ticket="([^"]+)"', fr_html)[1]
        comp_id = re.search(r'data-vr-component="(\d+)"', fr_html)[1]
        add_ev = re.search(r'data-vr-event="(\d+)"[^>]*data-vr-action="add"', fr_html)[1]
        en_ev = re.search(r'data-vr-event="(\d+)"[^>]*data-vr-action="en"', fr_html)[1]
        with websocket(anon, port, f"/_vr/socket?{ticket}") as (sock, stream):
            send_text(sock, f"{comp_id}:{add_ev}:".encode())
            frame1 = receive_text(stream).decode()
            assert "1 article" in frame1 and "1\u202f250,50" in frame1
            send_text(sock, f"{comp_id}:{add_ev}:".encode())
            frame2 = receive_text(stream).decode()
            assert "2 articles" in frame2 and "2\u202f501,00" in frame2
            send_text(sock, f"{comp_id}:{en_ev}:".encode())
            frame3 = receive_text(stream).decode()
            assert 'data-vr-locale="en"' in frame3
            assert "2 items" in frame3 and "2,501.00 EUR" in frame3


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(f"Usage : {sys.argv[0]} DEMO")
    with tempfile.TemporaryDirectory() as directory, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.close()
        media_dir = str(Path(directory) / "media")
        env = {
            **os.environ,
            "PORT": str(port),
            "VR_SQLITE": str(Path(directory) / "demo.sqlite"),
            "VR_DATABASE_URL": os.environ.get("VR_TEST_JOBS_MEDIA_POSTGRES", ""),
            "VR_MEDIA_DIR": media_dir,
            "VR_DB_METRICS": "1",
        }
        for variable in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
            env.pop(variable, None)
        run(Path(sys.argv[1]).resolve(), env, port, media_dir)
    print("Tâches différées durables, médias privés et i18n : OK")
