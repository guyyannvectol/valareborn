"""Verify end-to-end observability correlation across HTTP, DatabaseExecutor, AdminAudit, JobQueue, circuits and metrics."""

import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request

from admin import Admin, PASSWORD, PROJECTS, TASKS, ids, serve
from async_admin import receive_text, send_text, websocket
from authz_bulk import session_bearer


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


def read_json_logs(log_path):
    entries = []
    for line in log_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line:
            entries.append(json.loads(line))
    return entries


def wait_for_logs(log_path, predicate, timeout=5.0):
    deadline = time.monotonic() + timeout
    while True:
        entries = read_json_logs(log_path)
        if predicate(entries):
            return entries
        if time.monotonic() >= deadline:
            raise AssertionError(f"Entrée de journal structuré attendue absente ({len(entries)} lignes)")
        time.sleep(0.05)


def run(binary, env, port, log_path):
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
    for perm in ("tasks.view", "tasks.create", "tasks.update", "tasks.delete"):
        account("grant", "alice", perm)

    admin = Admin(port)
    alice = Admin(port)
    anon = Admin(port)

    with serve(binary, env, admin):
        # 1. Request ID propagation: valid incoming X-Request-ID is echoed; invalid is replaced.
        h_valid, _ = raw_request(anon, "/api/demo/projets/atlas/", "GET", 200, None, {"X-Request-ID": "trace-http-001"})
        assert h_valid["X-Request-ID"] == "trace-http-001"

        h_invalid, _ = raw_request(anon, "/api/demo/projets/atlas/", "GET", 200, None, {"X-Request-ID": "bad id !!"})
        generated = h_invalid["X-Request-ID"]
        assert generated and generated != "bad id !!" and " " not in generated

        # 2. Admin bulk action (running through DatabaseExecutor worker) -> AdminAudit carries X-Request-ID.
        admin.login("admin")
        admin.submit(PROJECTS, "create", field_title="alice")
        proj_alice, = ids(admin.request(PROJECTS))
        admin.submit(TASKS, "create", field_title="Tâche corrélée", field_done="0", field_project_id=proj_alice)
        task_id, = ids(admin.request(TASKS))

        alice.login("alice")
        alice_headers = session_bearer(alice)

        audit_cid = "trace-admin-bulk-42"
        bulk_form = urlencode({
            "csrf": alice.token,
            "action": "bulk",
            "bulk_action": "mark_done",
            f"selected_{task_id}": "1",
        }).encode("utf-8")
        # Reset task to done=0 first via admin policy route check: it's already done=0.
        raw_request(
            alice,
            "/admin/taches-politique/",
            "POST",
            303,
            bulk_form,
            {"Content-Type": "application/x-www-form-urlencoded", "X-Request-ID": audit_cid},
        )
        _, audit_body = raw_request(
            alice,
            f"/api/politique/audit/?model=tasks&correlation_id={audit_cid}",
            "GET",
            200,
            None,
            alice_headers,
        )
        audit_entries = json.loads(audit_body.decode())
        assert len(audit_entries) == 1, audit_entries
        assert audit_entries[0]["actor"] == "alice"
        assert audit_entries[0]["action"] == "bulk:mark_done"
        assert audit_entries[0]["record_id"] == int(task_id)
        assert audit_entries[0]["correlation_id"] == audit_cid

        # 3. Transactional JobQueue.enqueue from HTTP route -> vr_jobs.correlation_id -> worker log.
        job_cid = "trace-job-confirm-99"
        h_job, job_body = raw_request(
            alice,
            f"/api/politique/taches/{task_id}/confirmer/",
            "POST",
            201,
            b"",
            {**alice_headers, "X-Request-ID": job_cid},
        )
        assert h_job["X-Request-ID"] == job_cid
        job_id = json.loads(job_body.decode())["job_id"]

        _, jobs_body = raw_request(
            alice,
            f"/api/politique/jobs/?correlation_id={job_cid}",
            "GET",
            200,
            None,
            alice_headers,
        )
        jobs = json.loads(jobs_body.decode())
        assert len(jobs) == 1 and jobs[0]["id"] == job_id and jobs[0]["correlation_id"] == job_cid

        _, drain_body = raw_request(
            alice,
            "/api/politique/jobs/drain/",
            "POST",
            200,
            b"",
            {**alice_headers, "X-Request-ID": "trace-drain-call"},
        )
        assert json.loads(drain_body.decode()) == {"processed": 1}

        # 4. Interactive circuit WebSocket event carries derived correlation id in structured logs.
        _, page_body = raw_request(anon, "/i18n/?count=0", "GET", 200, None, {"X-Request-ID": "trace-page-ws"})
        html = page_body.decode()
        ticket = re.search(r'data-vr-ticket="([^"]+)"', html)[1]
        comp_id = re.search(r'data-vr-component="(\d+)"', html)[1]
        add_ev = re.search(r'data-vr-event="(\d+)"[^>]*data-vr-action="add"', html)[1]
        with websocket(anon, port, f"/_vr/socket?{ticket}") as (sock, stream):
            send_text(sock, f"{comp_id}:{add_ev}:".encode())
            frame = receive_text(stream).decode()
            assert "1 article" in frame

        # 5. Unified Prometheus metrics endpoint aggregates HTTP, circuits, DatabaseExecutor and JobQueue.
        _, metrics_body = raw_request(anon, "/_demo/metrics", "GET", 200)
        metrics_text = metrics_body.decode()
        assert "# TYPE vr_http_requests_total counter" in metrics_text
        assert 'vr_http_requests_total{method="GET",status="200"}' in metrics_text
        assert "# TYPE vr_http_request_duration_microseconds histogram" in metrics_text
        assert "# TYPE vr_circuits_active gauge" in metrics_text
        assert "# TYPE vr_circuits_pending gauge" in metrics_text
        assert "vr_db_queue_depth " in metrics_text
        assert "vr_db_job_duration_microseconds_count " in metrics_text
        assert 'vr_jobs_claimed_total{worker="demo-worker"} 1' in metrics_text
        assert 'vr_jobs_succeeded_total{worker="demo-worker"} 1' in metrics_text
        assert 'vr_jobs_queue_size{status="succeeded"} 1' in metrics_text

        # 6. Structured JSON logs contain correlated HTTP, DatabaseExecutor, JobQueue and circuit events.
        logs = wait_for_logs(
            log_path,
            lambda items: any(e.get("component") == "circuit" and e.get("event") == "event" for e in items),
        )
        assert any(
            e.get("component") == "http"
            and e.get("event") == "request_completed"
            and e.get("correlation_id") == "trace-http-001"
            for e in logs
        )
        assert any(
            e.get("component") == "database_executor"
            and e.get("event") == "job_completed"
            and e.get("correlation_id") == audit_cid
            for e in logs
        )
        assert any(
            e.get("component") == "job_queue"
            and e.get("event") == "succeeded"
            and e.get("correlation_id") == job_cid
            and e.get("job_id") == str(job_id)
            for e in logs
        )
        circuit_logs = [e for e in logs if e.get("component") == "circuit" and e.get("event") == "event"]
        assert circuit_logs and circuit_logs[0].get("correlation_id", "").endswith(":e1"), circuit_logs


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(f"Usage : {sys.argv[0]} DEMO")
    with tempfile.TemporaryDirectory(prefix="vr-observability-") as directory, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.close()
        log_path = Path(directory) / "app.jsonl"
        env = {
            **os.environ,
            "PORT": str(port),
            "VR_SQLITE": str(Path(directory) / "demo.sqlite"),
            "VR_DATABASE_URL": os.environ.get("VR_TEST_OBSERVABILITY_POSTGRES", ""),
            "VR_DB_METRICS": "1",
            "VR_LOG_FILE": str(log_path),
            "VR_LOG_LEVEL": "debug",
        }
        for variable in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
            env.pop(variable, None)
        run(Path(sys.argv[1]).resolve(), env, port, log_path)
    print("Observabilité, corrélation et métriques unifiées : OK")
