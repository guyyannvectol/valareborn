"""Reproducible load benchmark for ValaReborn (HTTP, private circuits SQL lock, durable JobQueue)."""

import argparse
import json
import os
import socket
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request

from admin import Admin, PASSWORD, PROJECTS, TASKS, ids, serve
from async_admin import send_text
from authz_bulk import session_bearer
from pilot_metrics import parse_metrics, percentile, register_and_verify
from public_accounts import confirmed, private_socket, ticket_of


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
        assert resp.code == expected, (method, path, resp.code, expected, body[:200])
        return resp.headers, body


def bench_http_and_jobs(demo_bin, dsn, http_iters, job_iters):
    with tempfile.TemporaryDirectory(prefix="vr-bench-demo-") as directory:
        work = Path(directory)
        port = free_port()
        env = {
            **os.environ,
            "PORT": str(port),
            "VR_SQLITE": str(work / "bench.sqlite"),
            "VR_DATABASE_URL": dsn or "",
            "VR_DB_METRICS": "1",
            "VR_DB_WORKERS": "4",
            "VR_DB_QUEUE": "64",
        }
        for var in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
            env.pop(var, None)

        def account(*args, password=False):
            subprocess.run(
                [demo_bin, "account", *args],
                env=env,
                check=True,
                input=PASSWORD + "\n" if password else "",
                text=True,
                stdout=subprocess.DEVNULL,
            )

        account("bootstrap", "admin", password=True)
        account("create", "alice", password=True)
        for perm in ("tasks.view", "tasks.update", "tasks.create"):
            account("grant", "alice", perm)

        admin = Admin(port)
        alice = Admin(port)
        anon = Admin(port)
        with serve(demo_bin, env, admin):
            # 1. HTTP SSR + JSON API benchmark.
            http_lat_ms = []
            t0 = time.perf_counter()
            for i in range(http_iters):
                path = "/api/demo/projets/atlas/" if i % 2 == 0 else "/i18n/?count=2"
                start = time.perf_counter()
                raw_request(anon, path, "GET", 200)
                http_lat_ms.append((time.perf_counter() - start) * 1000.0)
            http_elapsed = time.perf_counter() - t0

            # 2. Durable JobQueue transactional enqueue + drain benchmark.
            admin.login("admin")
            admin.submit(PROJECTS, "create", field_title="alice")
            proj_alice, = ids(admin.request(PROJECTS))
            for idx in range(job_iters):
                admin.submit(
                    TASKS,
                    "create",
                    field_title=f"Bench job {idx}",
                    field_done="0",
                    field_project_id=proj_alice,
                )
            alice.login("alice")
            headers = session_bearer(alice)
            _, tasks_body = raw_request(alice, "/api/politique/taches/", "GET", 200, None, headers)
            task_ids = [str(item["id"]) for item in json.loads(tasks_body.decode())]
            assert len(task_ids) == job_iters, (len(task_ids), job_iters)

            enqueue_lat_ms = []
            t_enq = time.perf_counter()
            for tid in task_ids:
                s = time.perf_counter()
                raw_request(alice, f"/api/politique/taches/{tid}/confirmer/", "POST", 201, b"", headers)
                enqueue_lat_ms.append((time.perf_counter() - s) * 1000.0)
            enq_elapsed = time.perf_counter() - t_enq

            t_drain = time.perf_counter()
            drained_total = 0
            while drained_total < job_iters:
                _, body = raw_request(alice, "/api/politique/jobs/drain/", "POST", 200, b"", headers)
                batch = json.loads(body.decode())["processed"]
                assert batch > 0
                drained_total += batch
            drain_elapsed = time.perf_counter() - t_drain

            _, metrics_raw = raw_request(anon, "/_demo/metrics", "GET", 200)
            metrics = parse_metrics(metrics_raw.decode())
            job_dur_count = metrics.get('vr_jobs_duration_microseconds_count{worker="demo-worker"}', 0)
            job_dur_sum = metrics.get('vr_jobs_duration_microseconds_sum{worker="demo-worker"}', 0)
            assert job_dur_count == job_iters

            return {
                "http": {
                    "requests": http_iters,
                    "throughput_rps": round(http_iters / http_elapsed, 1),
                    "p50_ms": round(statistics.median(http_lat_ms), 2),
                    "p95_ms": round(percentile(http_lat_ms, 0.95), 2),
                },
                "jobs": {
                    "count": job_iters,
                    "enqueue_p50_ms": round(statistics.median(enqueue_lat_ms), 2),
                    "enqueue_p95_ms": round(percentile(enqueue_lat_ms, 0.95), 2),
                    "enqueue_rps": round(job_iters / enq_elapsed, 1),
                    "drain_jobs_per_sec": round(job_iters / drain_elapsed, 1),
                    "mean_job_exec_us": round(job_dur_sum / job_dur_count, 1),
                },
            }


def bench_private_circuits(accounts_bin, dsn, circuit_iters):
    with tempfile.TemporaryDirectory(prefix="vr-bench-priv-") as directory:
        work = Path(directory)
        port = free_port()
        mail = work / "mail"
        sendmail = work / "sendmail"
        sendmail.write_text('#!/bin/sh\n[ "$1" = -i ] && [ "$2" = -t ] || exit 1\ncat >> mail\n')
        sendmail.chmod(0o700)
        env = {
            **os.environ,
            "PORT": str(port),
            "VR_ACCOUNTS_SENDMAIL": str(sendmail),
            "VR_ACCOUNTS_MAIL_FROM": "accounts@example.test",
            "VR_ACCOUNTS_METRICS": "1",
            "VR_DB_WORKERS": "2",
            "VR_DB_QUEUE": "16",
        }
        if dsn:
            env["VR_ACCOUNTS_POSTGRES"] = dsn
        else:
            env.pop("VR_ACCOUNTS_POSTGRES", None)

        with subprocess.Popen([accounts_bin], cwd=work, env=env, stdout=subprocess.DEVNULL) as process:
            try:
                Admin(port).wait(process)
                browser = register_and_verify(port, mail)
                ticket = ticket_of(browser.request("/member/"))
                lat_ms = []
                notebooks, pens = 0, 0
                t0 = time.perf_counter()
                with private_socket(browser, port, ticket) as (sock, stream):
                    key = confirmed(stream, 0, 0)
                    for step in range(circuit_iters):
                        if notebooks < 3 and step % 2 == 0:
                            event = b":3:1"
                            notebooks += 1
                        elif notebooks > 0 and step % 2 == 1:
                            event = b":3:2"
                            notebooks -= 1
                        else:
                            event = b":4:1"
                            pens += 1
                        start = time.perf_counter()
                        send_text(sock, key + event)
                        key = confirmed(stream, notebooks, pens)
                        lat_ms.append((time.perf_counter() - start) * 1000.0)
                elapsed = time.perf_counter() - t0
                metrics = parse_metrics(browser.request("/_demo/metrics"))
                scope = 'scope="packing-v1"'
                tx_count = metrics[f"vr_private_transaction_microseconds_count{{{scope}}}"]
                tx_sum = metrics[f"vr_private_transaction_microseconds_sum{{{scope}}}"]
                render_sum = metrics[f"vr_private_render_microseconds_sum{{{scope}}}"]
                return {
                    "events": circuit_iters,
                    "throughput_eps": round(circuit_iters / elapsed, 1),
                    "p50_ms": round(statistics.median(lat_ms), 2),
                    "p95_ms": round(percentile(lat_ms, 0.95), 2),
                    "mean_sql_tx_us": round(tx_sum / tx_count, 1),
                    "mean_render_us": round(render_sum / tx_count, 1),
                    "render_lock_share_pct": round((render_sum / tx_sum) * 100.0, 1) if tx_sum else 0.0,
                }
            finally:
                process.terminate()
                process.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("demo", type=Path)
    parser.add_argument("accounts", type=Path)
    parser.add_argument("--smoke", action="store_true", help="Mode rapide pour Meson CI")
    parser.add_argument("--json", dest="as_json", action="store_true", help="Sortie JSON structurée")
    parser.add_argument("--http-iters", type=int, default=60)
    parser.add_argument("--job-iters", type=int, default=25)
    parser.add_argument("--circuit-iters", type=int, default=30)
    args = parser.parse_args()

    http_iters = 16 if args.smoke else args.http_iters
    job_iters = 8 if args.smoke else args.job_iters
    circuit_iters = 12 if args.smoke else args.circuit_iters

    dsn_demo = os.environ.get("VR_BENCH_DEMO_POSTGRES", "")
    dsn_accounts = os.environ.get("VR_BENCH_ACCOUNTS_POSTGRES", "")
    backend = "PostgreSQL" if (dsn_demo or dsn_accounts) else "SQLite"

    demo_stats = bench_http_and_jobs(args.demo.resolve(), dsn_demo, http_iters, job_iters)
    priv_stats = bench_private_circuits(args.accounts.resolve(), dsn_accounts, circuit_iters)
    report = {"backend": backend, **demo_stats, "private_circuits": priv_stats}

    if args.as_json:
        print(json.dumps(report, indent=2, ensure_ascii=False))
    else:
        h = report["http"]
        j = report["jobs"]
        p = report["private_circuits"]
        print(
            f"Banc de charge [{backend}] :\n"
            f"  HTTP (n={h['requests']})          : {h['throughput_rps']} req/s | p50={h['p50_ms']} ms | p95={h['p95_ms']} ms\n"
            f"  Circuits privés (n={p['events']}) : {p['throughput_eps']} ev/s | p50={p['p50_ms']} ms | p95={p['p95_ms']} ms"
            f" | tx SQL moy={p['mean_sql_tx_us']} us (rendu={p['mean_render_us']} us, {p['render_lock_share_pct']}%)\n"
            f"  JobQueue (n={j['count']})         : enqueue {j['enqueue_rps']} job/s (p50={j['enqueue_p50_ms']} ms, p95={j['enqueue_p95_ms']} ms)"
            f" | drain {j['drain_jobs_per_sec']} job/s (exec moy={j['mean_job_exec_us']} us)"
        )


if __name__ == "__main__":
    main()
