"""Compare two local demo binaries with one populated SQLite snapshot and an open session."""
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import shutil
import socket
import sqlite3
import statistics
import subprocess
import sys
import tempfile
import time

from admin import Admin, PASSWORD, serve, session_bearer


def command(binary, env, *args):
    subprocess.run([binary, "account", *args], env=env, input=PASSWORD + "\n", text=True,
                   check=True, stdout=subprocess.DEVNULL)


def measure(binary, env, port, headers):
    with subprocess.Popen([binary, "serve"], env=env, stdout=subprocess.DEVNULL) as process:
        try:
            Admin(port).wait(process)
            client = HTTPConnection("127.0.0.1", port, timeout=5)
            elapsed = []
            for i in range(1100):
                start = time.perf_counter_ns()
                client.request("GET", "/api/politique/taches/", headers=headers)
                response = client.getresponse()
                body = response.read()
                end = time.perf_counter_ns()
                assert response.status == 200 and json.loads(body) == [{"id": 1, "done": False}]
                if i >= 100:
                    elapsed.append((end - start) / 1000)
            client.close()
            status = Path(f"/proc/{process.pid}/status").read_text()
            rss = int(status.split("VmRSS:")[1].split()[0])
            return sorted(elapsed)[949], rss
        finally:
            process.terminate()
            process.wait(timeout=5)


def compare(directory, previous, current):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    base = directory / "base.sqlite"
    env = dict(PATH=os.environ["PATH"], VR_SQLITE=str(base), PORT=str(port))
    command(previous, env, "create", "alice")
    command(previous, env, "grant", "alice", "tasks.view")
    client = Admin(port)
    with serve(previous, env, client):
        client.login("alice")
        headers = session_bearer(client)
    with sqlite3.connect(base) as db:
        db.execute("INSERT INTO projects(id,title) VALUES(1,'alice')")
        db.execute("INSERT INTO tasks(title,project_id) VALUES('Commande',1)")
    db.close()
    cases = {"reference": (previous, env), "off": (current, env)}
    for n in (0, 1, 100):
        path = directory / f"{n}.sqlite"
        shutil.copyfile(base, path)
        enabled = dict(env, VR_SQLITE=str(path), VR_ADMIN_GROUPS="1")
        command(current, enabled, "grant", "alice", "tasks.view")
        with sqlite3.connect(path) as db:
            for i in range(n):
                db.execute("INSERT INTO vr_admin_groups(group_key,label) VALUES(?,'test')", (str(i),))
                db.execute("INSERT INTO vr_admin_group_members VALUES(?,'alice')", (str(i),))
                db.execute("INSERT INTO vr_admin_group_permissions VALUES(?,'tasks.view')", (str(i),))
        db.close()
        cases[str(n)] = current, enabled
    results = {name: [] for name in cases}
    order = list(cases)
    if "--reverse" in sys.argv:
        order.reverse()
    for _ in range(5):
        for name in order:
            binary, config = cases[name]
            results[name].append(measure(binary, config, port, headers))
        order = order[1:] + order[:1]
    for name, samples in results.items():
        print(name, "p95_us, rss_KiB", json.dumps(samples), "medians", list(map(statistics.median, zip(*samples))))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work:
        compare(Path(work), *sys.argv[1:3])
