"""Compare two local demos on cloned SQLite or disposable PostgreSQL databases."""
from concurrent.futures import ThreadPoolExecutor
import importlib.util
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


def measure(binary, env, port, headers, clients):
    def batch(count):
        client = HTTPConnection("127.0.0.1", port, timeout=5)
        elapsed = []
        try:
            for _ in range(count):
                start = time.perf_counter_ns()
                client.request("GET", "/api/politique/taches/", headers=headers)
                response = client.getresponse()
                body = response.read()
                elapsed.append((time.perf_counter_ns() - start) / 1000)
                assert response.status == 200 and json.loads(body) == [{"id": 1, "done": False}]
            return elapsed
        finally:
            client.close()

    with subprocess.Popen([binary, "serve"], env=env, stdout=subprocess.DEVNULL) as process:
        try:
            Admin(port).wait(process)
            def cpu():
                ticks = Path(f"/proc/{process.pid}/stat").read_text().split()[13:15]
                return sum(map(int, ticks)) * 1000 / os.sysconf("SC_CLK_TCK")
            with ThreadPoolExecutor(clients) as pool:
                list(pool.map(batch, [100 // clients] * clients))
                initial = cpu()
                elapsed = sorted(t for series in pool.map(batch, [1000 // clients] * clients) for t in series)
                used = cpu() - initial
            status = Path(f"/proc/{process.pid}/status").read_text()
            rss = int(status.split("VmRSS:")[1].split()[0])
            return [elapsed[499], elapsed[949], elapsed[989], rss, used]
        finally:
            process.terminate()
            process.wait(timeout=5)


def compare(directory, previous, current, databases=None):
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    base = directory / "base.sqlite"
    env = dict(PATH=os.environ["PATH"], VR_SQLITE=str(base), PORT=str(port))
    if databases:
        env["VR_DATABASE_URL"] = databases["bench_demo"]
    def execute(config, sql):
        if databases:
            subprocess.run(["psql", "-Xq", "-v", "ON_ERROR_STOP=1", config["VR_DATABASE_URL"]],
                           input=sql, text=True, check=True)
        else:
            db = sqlite3.connect(config["VR_SQLITE"])
            try:
                db.executescript(sql)
            finally:
                db.close()
    command(previous, env, "create", "bob")
    command(previous, env, "create", "alice")
    command(previous, env, "grant", "alice", "tasks.view")
    client = Admin(port)
    with serve(previous, env, client):
        client.login("alice")
        headers = session_bearer(client)
    execute(env, """INSERT INTO projects(id,title) VALUES(1,'alice'),(2,'bob');
                 INSERT INTO tasks(title,project_id) VALUES('Commande',1),('Autre',2);""")
    cases = {"reference": (previous, env), "off": (current, env)}
    for name, database in zip(("0", "1", "100", "distinct"), ("core", "admin", "admin_groups", "groups_http")):
        n = 100 if name == "distinct" else int(name)
        path = directory / f"{name}.sqlite"
        enabled = dict(env, VR_SQLITE=str(path), VR_ADMIN_GROUPS="1")
        if databases:
            enabled["VR_DATABASE_URL"] = databases[database]
            execute(enabled, subprocess.check_output(["pg_dump", "--no-owner", env["VR_DATABASE_URL"]], text=True))
        else:
            shutil.copyfile(base, path)
        command(current, enabled, "grant", "alice", "tasks.view")
        for i in range(n):
            permission = f"tasks.extra{i}" if name == "distinct" else "tasks.view"
            execute(enabled, f"""INSERT INTO vr_admin_groups(group_key,label) VALUES('{i}','test');
                INSERT INTO vr_admin_group_members VALUES('{i}','alice');
                INSERT INTO vr_admin_group_permissions VALUES('{i}','{permission}');""")
        if name == "distinct":
            query = """SELECT permission FROM vr_permissions WHERE username='alice'
                UNION SELECT p.permission FROM vr_admin_group_members m JOIN vr_admin_group_permissions p
                ON p.group_key=m.group_key WHERE m.username='alice'"""
            if databases:
                execute(enabled, "ANALYZE; EXPLAIN ANALYZE " + query)
            else:
                with sqlite3.connect(path) as db:
                    print(db.execute("EXPLAIN QUERY PLAN " + query).fetchall())
                db.close()
        cases[name] = current, enabled
    clients = 1 if "--serial" in sys.argv else 4
    results = {name: [] for name in cases}
    order = list(cases)
    if "--reverse" in sys.argv:
        order.reverse()
    for _ in range(5):
        for name in order:
            binary, config = cases[name]
            results[name].append(measure(binary, config, port, headers, clients))
        order = order[1:] + order[:1]
    for name, samples in results.items():
        print(name, "p50/p95/p99_us,rss_KiB,cpu_ms", json.dumps(samples), "medians", list(map(statistics.median, zip(*samples))))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work:
        if "--postgres" in sys.argv:
            spec = importlib.util.spec_from_file_location("vr", Path(__file__).resolve().parents[1] / "tools/validate-release.py")
            vr = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(vr)
            with vr.postgres(Path(work) / "pg") as databases:
                compare(Path(work), *sys.argv[1:3], databases)
        else:
            compare(Path(work), *sys.argv[1:3])
