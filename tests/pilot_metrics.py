"""Measure latency, SQL lock duration, render cost and saturation on the private-circuit pilot."""

import os
import re
import socket
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from admin import Admin as Browser, csrf
from async_admin import expect_waiting, receive_text, send_text, sql_lock
from public_accounts import EMAIL, PASSWORD, closed, confirmed, private_socket, ticket_of


def parse_metrics(text):
    values = {}
    for line in text.splitlines():
        if not line or line.startswith("#"):
            continue
        name, raw = line.rsplit(" ", 1)
        values[name] = int(raw)
    return values


def percentile(samples, ratio):
    ordered = sorted(samples)
    index = min(len(ordered) - 1, int(len(ordered) * ratio))
    return ordered[index]


def register_and_verify(port, mail):
    browser = Browser(port)

    def submit(path, status=200, location=None, **fields):
        return browser.request(path, status, {"csrf": csrf(browser.request("/")), **fields}, location=location)

    submit("/register/", email=EMAIL, password=PASSWORD)
    submit("/login/", 303, "/member/", email=EMAIL, password=PASSWORD)
    submit("/request-verification/")
    deadline = time.monotonic() + 5
    code = None
    while time.monotonic() < deadline:
        if mail.exists():
            matches = re.findall(r"^([0-9a-f]{64})$", mail.read_text(), re.MULTILINE)
            if matches:
                code = matches[-1]
                break
        time.sleep(0.02)
    assert code is not None, "Code de vérification introuvable"
    submit("/verify/", 303, "/member/", code=code)
    return browser


def run_benchmark(binary):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    with tempfile.TemporaryDirectory(prefix="vr-pilot-metrics-") as work:
        work_path = Path(work)
        mail = work_path / "mail"
        sendmail = work_path / "sendmail"
        sendmail.write_text('#!/bin/sh\n[ "$1" = -i ] && [ "$2" = -t ] || exit 1\ncat >> mail\n')
        sendmail.chmod(0o700)
        env = {
            **os.environ,
            "PORT": str(port),
            "VR_ACCOUNTS_SENDMAIL": str(sendmail),
            "VR_ACCOUNTS_MAIL_FROM": "accounts@example.test",
            "VR_ACCOUNTS_METRICS": "1",
            "VR_DB_WORKERS": "1",
            "VR_DB_QUEUE": "1",
        }
        with subprocess.Popen([binary], cwd=work, env=env, stdout=subprocess.DEVNULL) as process:
            try:
                Browser(port).wait(process)
                browser = register_and_verify(port, mail)
                ticket = ticket_of(browser.request("/member/"))

                # 1. Measure sequential round-trip latency, SQL lock duration and render cost.
                latencies_ms = []
                notebooks, pens = 0, 0
                with private_socket(browser, port, ticket) as (sock, stream):
                    key = confirmed(stream, 0, 0)
                    for step in range(20):
                        if notebooks < 3 and step % 2 == 0:
                            event = b":3:1"
                            notebooks += 1
                        elif notebooks > 0 and step % 2 == 1:
                            event = b":3:2"
                            notebooks -= 1
                        else:
                            event = b":4:1"
                            pens += 1
                        started = time.perf_counter()
                        send_text(sock, key + event)
                        key = confirmed(stream, notebooks, pens)
                        latencies_ms.append((time.perf_counter() - started) * 1000.0)

                metrics = parse_metrics(browser.request("/_demo/metrics"))
                scope = 'scope="packing-v1"'
                assert metrics[f"vr_private_connects_total{{{scope}}}"] == 1
                assert metrics[f"vr_private_events_total{{{scope}}}"] == 20
                assert metrics[f"vr_private_conflicts_total{{{scope}}}"] == 0
                assert metrics[f"vr_private_rejected_total{{{scope}}}"] == 0
                total_ops = 21
                tx_count = metrics[f"vr_private_transaction_microseconds_count{{{scope}}}"]
                tx_sum = metrics[f"vr_private_transaction_microseconds_sum{{{scope}}}"]
                render_count = metrics[f"vr_private_render_microseconds_count{{{scope}}}"]
                render_sum = metrics[f"vr_private_render_microseconds_sum{{{scope}}}"]
                dur_count = metrics[f"vr_private_event_duration_microseconds_count{{{scope}}}"]
                dur_sum = metrics[f"vr_private_event_duration_microseconds_sum{{{scope}}}"]
                assert tx_count == total_ops and render_count == total_ops and dur_count == total_ops
                assert render_sum <= tx_sum, (render_sum, tx_sum)

                # 2. Measure optimistic conflict and executor saturation under SQL lock.
                with private_socket(browser, port, ticket) as (s1, r1):
                    k1 = confirmed(r1, notebooks, pens)
                    with private_socket(browser, port, ticket) as (s2, r2):
                        k2 = confirmed(r2, notebooks, pens)
                        with private_socket(browser, port, ticket) as (s3, r3):
                            k3 = confirmed(r3, notebooks, pens)
                            lock_env = {
                                "VR_SQLITE": work_path / "accounts.sqlite3",
                                "VR_DATABASE_URL": os.getenv("VR_ACCOUNTS_POSTGRES"),
                            }
                            # With 1 worker and queue capacity 1, the 3rd concurrent event must be rejected (1011).
                            with sql_lock(lock_env, table="packing_orders"):
                                send_text(s1, k1 + b":3:1")
                                expect_waiting(s1)
                                send_text(s2, k2 + b":4:1")
                                expect_waiting(s2)
                                send_text(s3, k3 + b":3:1")
                                closed(r3, 1011)
                            # After lock release: s1 succeeds (notebooks + 1), s2 hits optimistic conflict.
                            notebooks += 1
                            confirmed(r1, notebooks, pens, conflict=False)
                            confirmed(r2, notebooks, pens, conflict=True)

                after = parse_metrics(browser.request("/_demo/metrics"))
                assert after[f"vr_private_conflicts_total{{{scope}}}"] == 1
                assert after[f"vr_private_rejected_total{{{scope}}}"] == 1
                assert after["vr_db_rejected_total"] >= 1
                assert after["vr_db_queue_peak"] >= 1

                # Verify final state consistency in SQL after conflict + saturation.
                final_html = browser.request("/member/")
                assert 'name="revision" value="21"' in final_html, final_html
                assert f'name="notebooks" value="{notebooks}"' in final_html

                mean_tx = tx_sum / tx_count
                mean_render = render_sum / render_count
                mean_dur = dur_sum / dur_count
                render_pct = (render_sum / tx_sum * 100.0) if tx_sum else 0.0
                print(
                    f"Pilote 0.16 (n=20) : latence p50={statistics.median(latencies_ms):.2f} ms, "
                    f"p95={percentile(latencies_ms, 0.95):.2f} ms, max={max(latencies_ms):.2f} ms | "
                    f"tx SQL moy={mean_tx:.0f} us, rendu sous verrou moy={mean_render:.0f} us ({render_pct:.1f}%), "
                    f"event total moy={mean_dur:.0f} us | conflit=1, rejet saturation=1"
                )
            finally:
                process.terminate()
                process.wait(timeout=5)


if __name__ == "__main__":
    run_benchmark(Path(sys.argv[1]).resolve())
