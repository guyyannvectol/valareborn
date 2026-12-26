"""Multi-instance failure, concurrency and saturation tests (SQLite, PostgreSQL, Redis)."""

import json
import os
import re
import shutil
import signal
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request

from admin import Admin, PASSWORD, PROJECTS, TASKS, ids, serve
from async_admin import expect_waiting, receive_text, send_text, sql_lock, websocket
from authz_bulk import session_bearer
from pilot_metrics import parse_metrics, register_and_verify
from public_accounts import closed, confirmed, private_socket, ticket_of


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def raw_request(client, path, method="GET", expected=200, data=None, headers=None):
    req = Request(
        client.origin + path,
        data=data,
        headers={"Origin": client.origin, **(headers or {})},
        method=method,
    )
    try:
        resp = client.opener.open(req, timeout=10)
    except HTTPError as error:
        resp = error
    with resp:
        body = resp.read()
        assert resp.code == expected, (method, path, resp.code, expected, body[:300])
        return resp.headers, body


def sql_exec(dsn, sqlite_path, statement):
    if dsn:
        subprocess.run(
            ["psql", "-X", "-v", "ON_ERROR_STOP=1", dsn, "-c", statement],
            check=True,
            stdout=subprocess.DEVNULL,
        )
    else:
        with sqlite3.connect(sqlite_path, timeout=10) as conn:
            conn.execute(statement)
            conn.commit()


def sql_scalar(dsn, sqlite_path, query):
    if dsn:
        out = subprocess.check_output(
            ["psql", "-XAt", dsn, "-c", query],
            text=True,
        ).strip()
        return out
    with sqlite3.connect(sqlite_path, timeout=10) as conn:
        row = conn.execute(query).fetchone()
        return "" if row is None or row[0] is None else str(row[0])


def test_private_circuit_failover_and_saturation(accounts_bin, work_path, dsn):
    port_a, port_b = free_port(), free_port()
    mail = work_path / "mail"
    sendmail = work_path / "sendmail"
    sendmail.write_text('#!/bin/sh\n[ "$1" = -i ] && [ "$2" = -t ] || exit 1\ncat >> mail\n')
    sendmail.chmod(0o700)
    log_a = work_path / "accounts-a.jsonl"
    log_b = work_path / "accounts-b.jsonl"
    base_env = {
        **os.environ,
        "VR_ACCOUNTS_SENDMAIL": str(sendmail),
        "VR_ACCOUNTS_MAIL_FROM": "accounts@example.test",
        "VR_ACCOUNTS_METRICS": "1",
        "VR_DB_WORKERS": "1",
        "VR_DB_QUEUE": "1",
    }
    if dsn:
        base_env["VR_ACCOUNTS_POSTGRES"] = dsn
    else:
        base_env.pop("VR_ACCOUNTS_POSTGRES", None)

    env_a = {**base_env, "PORT": str(port_a), "VR_LOG_FILE": str(log_a)}
    env_b = {**base_env, "PORT": str(port_b), "VR_LOG_FILE": str(log_b)}

    proc_a = subprocess.Popen([accounts_bin], cwd=work_path, env=env_a, stdout=subprocess.DEVNULL)
    proc_b = subprocess.Popen([accounts_bin], cwd=work_path, env=env_b, stdout=subprocess.DEVNULL)
    try:
        Admin(port_a).wait(proc_a)
        Admin(port_b).wait(proc_b)

        browser_a = register_and_verify(port_a, mail)
        ticket_a = ticket_of(browser_a.request("/member/"))

        # Mutate state on instance A (notebooks: 0 -> 1 -> 2), then abruptly kill instance A.
        with private_socket(browser_a, port_a, ticket_a) as (sock_a, stream_a):
            key = confirmed(stream_a, 0, 0)
            send_text(sock_a, key + b":3:1")
            key = confirmed(stream_a, 1, 0)
            send_text(sock_a, key + b":3:1")
            confirmed(stream_a, 2, 0)
            proc_a.send_signal(signal.SIGKILL)
            proc_a.wait(timeout=5)
            proc_a = None

        # Re-point the same browser session cookie jar to instance B and resume from SQL without data loss.
        browser_b = browser_a
        browser_b.origin = f"http://localhost:{port_b}"
        member_html = browser_b.request("/member/")
        assert 'name="notebooks" value="2"' in member_html
        assert 'name="revision" value="2"' in member_html
        ticket_b = ticket_of(member_html)

        with private_socket(browser_b, port_b, ticket_b) as (sock_b, stream_b):
            key_b = confirmed(stream_b, 2, 0)
            send_text(sock_b, key_b + b":3:1")
            confirmed(stream_b, 3, 0)

        # Verify saturation on instance B under SQL lock -> 1011 rejection + Prometheus counters.
        with private_socket(browser_b, port_b, ticket_b) as (s1, r1):
            k1 = confirmed(r1, 3, 0)
            with private_socket(browser_b, port_b, ticket_b) as (s2, r2):
                k2 = confirmed(r2, 3, 0)
                with private_socket(browser_b, port_b, ticket_b) as (s3, r3):
                    k3 = confirmed(r3, 3, 0)
                    lock_env = {
                        "VR_SQLITE": work_path / "accounts.sqlite3",
                        "VR_DATABASE_URL": dsn or "",
                    }
                    with sql_lock(lock_env, table="packing_orders"):
                        send_text(s1, k1 + b":4:1")
                        expect_waiting(s1)
                        send_text(s2, k2 + b":4:1")
                        expect_waiting(s2)
                        send_text(s3, k3 + b":4:1")
                        closed(r3, 1011)
                    confirmed(r1, 3, 1, conflict=False)
                    confirmed(r2, 3, 1, conflict=True)

        metrics_b = parse_metrics(browser_b.request("/_demo/metrics"))
        scope = 'scope="packing-v1"'
        assert metrics_b[f"vr_private_rejected_total{{{scope}}}"] == 1
        assert metrics_b[f"vr_private_conflicts_total{{{scope}}}"] == 1
        assert metrics_b["vr_db_rejected_total"] >= 1

        # Verify structured JSON logs recorded correlated private_circuit events on both instances.
        logs_a = [json.loads(line) for line in log_a.read_text().splitlines() if line.strip()]
        logs_b = [json.loads(line) for line in log_b.read_text().splitlines() if line.strip()]
        assert any(e.get("component") == "private_circuit" and e.get("event") == "event" for e in logs_a)
        assert any(e.get("component") == "private_circuit" and e.get("event") == "rejected" for e in logs_b)
    finally:
        for proc in (proc_a, proc_b):
            if proc is not None and proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)


def test_multi_worker_jobs_and_lease_recovery(demo_bin, work_path, dsn):
    sqlite_path = work_path / "jobs.sqlite"
    base_env = {
        **os.environ,
        "VR_SQLITE": str(sqlite_path),
        "VR_DATABASE_URL": dsn or "",
        "VR_DB_METRICS": "1",
        "VR_DB_WORKERS": "2",
        "VR_DB_QUEUE": "16",
    }
    for var in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
        base_env.pop(var, None)

    def account(*args, password=False):
        subprocess.run(
            [demo_bin, "account", *args],
            env=base_env,
            check=True,
            input=PASSWORD + "\n" if password else "",
            text=True,
            stdout=subprocess.DEVNULL,
        )

    account("bootstrap", "admin", password=True)
    account("create", "alice", password=True)
    for perm in ("tasks.view", "tasks.update", "tasks.create"):
        account("grant", "alice", perm)

    port_a, port_b = free_port(), free_port()
    env_a = {**base_env, "PORT": str(port_a), "VR_WORKER_ID": "worker-a", "VR_JOB_POLL_MS": "30"}
    env_b = {**base_env, "PORT": str(port_b), "VR_WORKER_ID": "worker-b", "VR_JOB_POLL_MS": "30"}

    # Start worker-a (and worker-b when running on PostgreSQL where concurrent writers use FOR UPDATE SKIP LOCKED).
    admin_a = Admin(port_a)
    with serve(demo_bin, env_a, admin_a):
        proc_b = None
        if dsn:
            proc_b = subprocess.Popen([demo_bin], env=env_b, stdout=subprocess.DEVNULL)
            Admin(port_b).wait(proc_b)
        try:
            admin_a.login("admin")
            admin_a.submit(PROJECTS, "create", field_title="alice")
            proj_alice, = ids(admin_a.request(PROJECTS))

            job_count = 20 if dsn else 10
            for idx in range(job_count):
                admin_a.submit(
                    TASKS,
                    "create",
                    field_title=f"Commande multi-worker {idx}",
                    field_done="0",
                    field_project_id=proj_alice,
                )
            task_ids = ids(admin_a.request(TASKS))
            assert len(task_ids) == job_count

            alice_a = Admin(port_a)
            alice_a.login("alice")
            headers_a = session_bearer(alice_a)

            if dsn:
                alice_b = Admin(port_b)
                alice_b.login("alice")
                headers_b = session_bearer(alice_b)

            def enqueue_one(pair):
                idx, tid = pair
                client = alice_b if (dsn and idx % 2 == 1) else alice_a
                hdrs = headers_b if (dsn and idx % 2 == 1) else headers_a
                cid = f"trace-mw-{idx}"
                _, body = raw_request(
                    client,
                    f"/api/politique/taches/{tid}/confirmer/",
                    "POST",
                    201,
                    b"",
                    {**hdrs, "X-Request-ID": cid},
                )
                return json.loads(body.decode())["job_id"]

            with ThreadPoolExecutor(max_workers=4) as pool:
                enqueued_ids = list(pool.map(enqueue_one, enumerate(task_ids)))
            assert len(set(enqueued_ids)) == job_count

            # Wait for background polling workers to process all jobs without duplication.
            deadline = time.monotonic() + 15.0
            while True:
                done_count = int(sql_scalar(dsn, sqlite_path, "SELECT COUNT(*) FROM vr_jobs WHERE status = 'succeeded'"))
                if done_count == job_count:
                    break
                if time.monotonic() >= deadline:
                    raise AssertionError(f"Seules {done_count}/{job_count} tâches terminées")
                time.sleep(0.05)

            # Verify every task received its confirmation note exactly once.
            confirmed_notes = int(
                sql_scalar(dsn, sqlite_path, "SELECT COUNT(*) FROM tasks WHERE notes = 'Confirmation envoyée à alice'")
            )
            assert confirmed_notes == job_count, (confirmed_notes, job_count)

            # Verify combined Prometheus succeeded counter across active workers equals job_count.
            _, metrics_a_raw = raw_request(Admin(port_a), "/_demo/metrics", "GET", 200)
            metrics_a = parse_metrics(metrics_a_raw.decode())
            total_succeeded = metrics_a.get('vr_jobs_succeeded_total{worker="worker-a"}', 0)
            if dsn:
                _, metrics_b_raw = raw_request(Admin(port_b), "/_demo/metrics", "GET", 200)
                metrics_b = parse_metrics(metrics_b_raw.decode())
                total_succeeded += metrics_b.get('vr_jobs_succeeded_total{worker="worker-b"}', 0)
            assert total_succeeded == job_count, (total_succeeded, job_count)

            # Simulate two crashed-worker expired leases: one recoverable (attempts=1/3), one exhausted (attempts=3/3).
            admin_a.submit(
                TASKS,
                "create",
                field_title="Reprise bail expiré",
                field_done="0",
                field_project_id=proj_alice,
            )
            all_ids = ids(admin_a.request(TASKS))
            reclaim_task = [tid for tid in all_ids if tid not in task_ids][0]
            expired_ts = int(time.time()) - 120
            sql_exec(
                dsn,
                sqlite_path,
                "INSERT INTO vr_jobs (kind, idempotency_key, payload, status, attempts, max_attempts, "
                "run_after, locked_by, locked_until, created_at, updated_at, correlation_id) "
                f"VALUES ('confirm_task', 'reclaim-1', '{reclaim_task}:alice', 'running', 1, 3, "
                f"{expired_ts}, 'crashed-worker', {expired_ts}, {expired_ts}, {expired_ts}, 'trace-reclaim-1')",
            )
            sql_exec(
                dsn,
                sqlite_path,
                "INSERT INTO vr_jobs (kind, idempotency_key, payload, status, attempts, max_attempts, "
                "run_after, locked_by, locked_until, created_at, updated_at, correlation_id) "
                f"VALUES ('confirm_task', 'dead-lease-1', '{reclaim_task}:alice', 'running', 3, 3, "
                f"{expired_ts}, 'crashed-worker', {expired_ts}, {expired_ts}, {expired_ts}, 'trace-dead-1')",
            )

            deadline = time.monotonic() + 10.0
            while True:
                st_reclaim = sql_scalar(
                    dsn, sqlite_path, "SELECT status FROM vr_jobs WHERE idempotency_key = 'reclaim-1'"
                )
                st_dead = sql_scalar(
                    dsn, sqlite_path, "SELECT status FROM vr_jobs WHERE idempotency_key = 'dead-lease-1'"
                )
                if st_reclaim == "succeeded" and st_dead == "dead":
                    break
                if time.monotonic() >= deadline:
                    raise AssertionError(f"Reprise de baux expirés incomplète : reclaim={st_reclaim}, dead={st_dead}")
                time.sleep(0.05)

            attempts_reclaimed = int(
                sql_scalar(dsn, sqlite_path, "SELECT attempts FROM vr_jobs WHERE idempotency_key = 'reclaim-1'")
            )
            assert attempts_reclaimed == 2, attempts_reclaimed
        finally:
            if proc_b is not None and proc_b.poll() is None:
                proc_b.terminate()
                proc_b.wait(timeout=5)


def test_public_resumable_circuit_and_http_saturation(demo_bin, work_path, dsn):
    # 1. Verify clean HTTP 503 + Retry-After saturation on DatabaseExecutor.
    sqlite_sat = work_path / "sat.sqlite"
    sat_port = free_port()
    sat_env = {
        **os.environ,
        "PORT": str(sat_port),
        "VR_SQLITE": str(sqlite_sat),
        "VR_DATABASE_URL": dsn or "",
        "VR_DB_WORKERS": "1",
        "VR_DB_QUEUE": "0",
        "VR_DB_METRICS": "1",
    }
    for var in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
        sat_env.pop(var, None)

    if not dsn:
        subprocess.run(
            [demo_bin, "account", "bootstrap", "admin"],
            env=sat_env,
            check=True,
            input=PASSWORD + "\n",
            text=True,
            stdout=subprocess.DEVNULL,
        )
    admin_sat = Admin(sat_port)
    with serve(demo_bin, sat_env, admin_sat):
        admin_sat.login("admin")
        # Hold exclusive SQL lock so worker 1 blocks on a write and a concurrent admin POST hits queue=0 -> 503!
        lock_env = {"VR_SQLITE": sqlite_sat, "VR_DATABASE_URL": dsn or ""}
        first_done = []

        def run_first():
            try:
                req = Request(
                    admin_sat.origin + TASKS,
                    data=f"action=create&csrf={admin_sat.token}&field_title=First&field_done=0".encode(),
                    headers={"Origin": admin_sat.origin, "Content-Type": "application/x-www-form-urlencoded"},
                    method="POST",
                )
                try:
                    resp = admin_sat.opener.open(req, timeout=10)
                except HTTPError as err:
                    resp = err
                with resp:
                    first_done.append(resp.code)
            except Exception as exc:
                first_done.append(exc)

        with ThreadPoolExecutor(max_workers=1) as pool:
            with sql_lock(lock_env, table="tasks"):
                fut = pool.submit(run_first)
                deadline = time.monotonic() + 5.0
                while True:
                    _, m_raw = raw_request(Admin(sat_port), "/_demo/db-metrics", "GET", 200)
                    if "vr_db_workers_active 1\n" in m_raw.decode():
                        break
                    if time.monotonic() >= deadline:
                        raise AssertionError("Le travailleur SQL n’est pas devenu actif sous verrou")
                    time.sleep(0.02)

                h_sat, body_sat = raw_request(
                    admin_sat,
                    TASKS,
                    "POST",
                    503,
                    f"action=create&csrf={admin_sat.token}&field_title=Rejected&field_done=0".encode(),
                    {"Content-Type": "application/x-www-form-urlencoded"},
                )
                assert h_sat.get("Retry-After") == "1", dict(h_sat)
                assert "Serveur occupé" in body_sat.decode()
            fut.result(timeout=10)
        assert first_done == [303], first_done

    # 2. If redis-server is present, verify public resumable circuit failover across 2 instances & Redis outage.
    if not shutil.which("redis-server"):
        return

    redis_port = free_port()
    redis_dir = work_path / "redis"
    redis_dir.mkdir()
    redis_cmd = [
        "redis-server", "--bind", "127.0.0.1", "--port", str(redis_port),
        "--save", "", "--appendonly", "no", "--dir", str(redis_dir),
    ]
    redis_proc = subprocess.Popen(redis_cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        deadline = time.monotonic() + 5.0
        while True:
            try:
                with socket.create_connection(("127.0.0.1", redis_port), timeout=1):
                    break
            except ConnectionRefusedError:
                if redis_proc.poll() is not None or time.monotonic() >= deadline:
                    raise
                time.sleep(0.05)

        port_1, port_2 = free_port(), free_port()
        common = {
            **os.environ,
            "VR_REDIS_HOST": "127.0.0.1",
            "VR_REDIS_PORT": str(redis_port),
        }
        for var in ("VR_ORIGIN", "VR_BIND_ALL", "VR_DATABASE_URL"):
            common.pop(var, None)
        env_1 = {**common, "PORT": str(port_1), "VR_INSTANCE_ID": "demo1", "VR_SQLITE": str(work_path / "r1.sqlite")}
        env_2 = {**common, "PORT": str(port_2), "VR_INSTANCE_ID": "demo2", "VR_SQLITE": str(work_path / "r2.sqlite")}

        p1 = subprocess.Popen([demo_bin], env=env_1, stdout=subprocess.DEVNULL)
        p2 = subprocess.Popen([demo_bin], env=env_2, stdout=subprocess.DEVNULL)
        try:
            c1, c2 = Admin(port_1), Admin(port_2)
            c1.wait(p1)
            c2.wait(p2)

            html = c1.request("/reprise/")
            ticket = re.search(r'data-vr-ticket="(r\.v1\.[^"]+)"', html)[1]
            comp_id = re.search(r'data-vr-component="(\d+)"', html)[1]

            with websocket(c1, port_1, f"/_vr/socket?{ticket}") as (s1, r1):
                assert b"<output data-vr-state>0</output>" in receive_text(r1)
                assert receive_text(r1) == b"ready\n"
                send_text(s1, f"{comp_id}:1:".encode())
                assert b"<output data-vr-state>1</output>" in receive_text(r1)
                send_text(s1, f"{comp_id}:1:".encode())
                assert b"<output data-vr-state>2</output>" in receive_text(r1)
                # Kill instance 1 abruptly!
                p1.send_signal(signal.SIGKILL)
                p1.wait(timeout=5)
                p1 = None

            # Reconnect the exact same r.v1.* ticket against instance 2 -> resumes at state 2 -> 3!
            with websocket(c2, port_2, f"/_vr/socket?{ticket}") as (s2, r2):
                assert b"<output data-vr-state>2</output>" in receive_text(r2)
                assert receive_text(r2) == b"ready\n"
                send_text(s2, f"{comp_id}:1:".encode())
                assert b"<output data-vr-state>3</output>" in receive_text(r2)

            # Stop Redis -> creating a new resumable circuit returns HTTP 503 cleanly.
            redis_proc.terminate()
            redis_proc.wait(timeout=5)
            redis_proc = None
            raw_request(c2, "/reprise/", "GET", 503)
        finally:
            for p in (p1, p2):
                if p is not None and p.poll() is None:
                    p.terminate()
                    p.wait(timeout=5)
    finally:
        if redis_proc is not None and redis_proc.poll() is None:
            redis_proc.terminate()
            redis_proc.wait(timeout=5)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(f"Usage : {sys.argv[0]} DEMO ACCOUNTS")
    demo_bin = Path(sys.argv[1]).resolve()
    accounts_bin = Path(sys.argv[2]).resolve()
    dsn_accounts = os.environ.get("VR_HARDENING_ACCOUNTS_POSTGRES", "")
    dsn_demo = os.environ.get("VR_HARDENING_DEMO_POSTGRES", "")
    with tempfile.TemporaryDirectory(prefix="vr-hardening-") as directory:
        root = Path(directory)
        (root / "priv").mkdir()
        (root / "jobs").mkdir()
        (root / "resumable").mkdir()
        test_private_circuit_failover_and_saturation(accounts_bin, root / "priv", dsn_accounts)
        test_multi_worker_jobs_and_lease_recovery(demo_bin, root / "jobs", dsn_demo)
        test_public_resumable_circuit_and_http_saturation(demo_bin, root / "resumable", dsn_demo)
    backend = "PostgreSQL" if (dsn_accounts or dsn_demo) else "SQLite"
    print(f"Durcissement multi-instance, concurrence JobQueue, reprise et saturation ({backend}) : OK")
