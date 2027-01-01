"""Upgrade a populated demo and exercise group-derived access over real HTTP."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
from urllib.error import HTTPError
from urllib.request import Request
from urllib.parse import urlencode

from admin import Admin, PASSWORD, PROJECTS, TASKS, ids, serve, session_bearer
from async_admin import connect, cookie, expect_status, expect_waiting, send_request, sql_lock

GROUPS = "/admin/groups/"
POLICY = "/admin/taches-politique/"
API = "/api/politique/taches/"


def port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def race(client, data):
    req = Request(client.origin + GROUPS, urlencode(data).encode(), {"Origin": client.origin})
    try:
        client.opener.open(req, timeout=5)
    except HTTPError as error:
        with error:
            if error.code == 409:
                assert "version 4" in error.read().decode()
            return error.code
    raise AssertionError("Unexpected success without redirect")


def saturation(env, number, root):
    session = cookie(root, "vr_session")
    with connect(number) as running, connect(number) as waiting, connect(number) as extra:
        with sql_lock(env, readers_allowed=True, table="vr_admin_groups"):
            send_request(running, number, GROUPS, session, dict(action="create", key="busy",
                         target="Test", csrf=root.token))
            expect_waiting(running)
            send_request(waiting, number, GROUPS, session)
            expect_waiting(waiting)
            send_request(extra, number, GROUPS, session, dict(action="grant", key="team",
                         target="tasks.delete", revision=4, csrf=root.token))
            assert "tasks.delete" in expect_status(extra, 503)
        expect_status(running, 303)
        expect_status(waiting, 200)


def reassign_during_confirmation(dsn, alice, task):
    """The row changes owner while the HTTP transaction waits for its lock."""
    command = ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-d", dsn]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as db:
        def statement(sql):
            db.stdin.write(sql + ";\nSELECT 'ready';\n")
            db.stdin.flush()
            assert db.stdout.readline().strip() == "ready"

        number = int(alice.origin.rsplit(":", 1)[1])
        try:
            statement(f"BEGIN; UPDATE tasks SET project_id=(SELECT id FROM projects WHERE title='bob') WHERE id={int(task)}")
            with connect(number) as sock:
                send_request(sock, number, API + task + "/confirmer/", cookie(alice, "vr_session"), {})
                expect_waiting(sock)
                statement("COMMIT")
                expect_status(sock, 403)
            alice.request(API + task + "/", 403, headers=session_bearer(alice))
            statement(f"UPDATE tasks SET project_id=(SELECT id FROM projects WHERE title='alice') WHERE id={int(task)}")
        finally:
            db.communicate(timeout=5)
            assert db.returncode == 0


def run(directory):
    binary = sys.argv[1]
    previous = os.getenv("VR_GROUPS_PREVIOUS", binary)
    number = port()
    env = dict(PATH=os.environ["PATH"], PORT=str(number), VR_SQLITE=str(Path(directory) / "test.sqlite"),
               VR_DB_WORKERS="1", VR_DB_QUEUE="1")
    dsn = os.getenv("VR_TEST_GROUPS_HTTP_POSTGRES")
    if dsn:
        env["VR_DATABASE_URL"] = dsn
    for args in [["bootstrap", "admin"], ["create", "alice"], ["grant", "alice", "tasks.view"]]:
        subprocess.run([previous, "account", *args], input=PASSWORD + "\n", text=True, env=env, check=True)
    root, alice = Admin(number), Admin(number)
    with serve(previous, env, root):
        root.login("admin")
        alice.login("alice")
        for owner in ("alice", "bob"):
            root.submit(PROJECTS, "create", field_title=owner)
            project = ids(root.request(PROJECTS))[0]
            root.submit(TASKS, "create", field_title="Commande " + owner, field_project_id=project, field_done="0")
        bob_id, alice_id = ids(root.request(TASKS))
    with serve(binary, dict(env, VR_ADMIN_GROUPS="schema"), root):
        root.request(GROUPS, 404)
        alice.request(POLICY)
    env["VR_ADMIN_GROUPS"] = "1"
    with ExitStack() as stack:
        stack.enter_context(serve(binary, env, root))
        other = Admin(port() if dsn else number)
        if dsn:
            stack.enter_context(serve(binary, dict(env, PORT=other.origin.rsplit(":", 1)[1]), other))
            alice.origin = other.origin
        other.login("admin")
        Admin(number).request(GROUPS, 303)
        alice.request(GROUPS, 403)
        form = dict(action="create", key="team", target="<Préparation>", csrf=root.token)
        alice.request(GROUPS, 403, dict(form, csrf=alice.token))
        root.request(GROUPS, 403, dict(form, csrf="bad"))
        root.request(GROUPS, 403, form, headers={"Origin": "https://invalid.example"})
        root.request(GROUPS, 303, form)
        for bad in ("4294967296", "-1", "0x10", "9223372036854775808"):
            root.request(GROUPS + "?offset=" + bad, 400)
            # A revision is int64, unlike the bounded pagination offset.
            root.submit(GROUPS, "rename", 409 if bad == "4294967296" else 400,
                        key="team", target="Test", revision=bad)
        assert "&lt;Préparation&gt;" in root.request(GROUPS)
        root.submit(GROUPS, "add", key="team", target="alice", revision=1)
        root.submit(GROUPS, "grant", key="team", target="tasks.view", revision=2)
        assert root.request(GROUPS + "?username=alice").count("tasks.view") == 2
        subprocess.run([binary, "account", "revoke", "alice", "tasks.view"], env=env, check=True)
        with ThreadPoolExecutor(2) as pool:
            results = [pool.submit(race, c, dict(action="grant", key="team", target="tasks.update",
                       revision=3, csrf=c.token)) for c in (root, other)]
            assert sorted(r.result() for r in results) == [303, 409]
        saturation(env, number, root)
        for url in (TASKS, POLICY, POLICY + "?q=commande", POLICY + "export.csv?q=commande", POLICY + "?export=csv"):
            body = alice.request(url)
            assert "Commande alice" in body and "Commande bob" not in body, url
        alice.request(API + bob_id + "/", 403, headers=session_bearer(alice))
        alice.request(API + alice_id + "/", headers=session_bearer(alice))
        alice.request(API + bob_id + "/confirmer/", 403, {}, headers=session_bearer(alice))
        if dsn:
            reassign_during_confirmation(dsn, alice, alice_id)
        for task, action, code in [(bob_id, "mark_done", 403), (alice_id, "bulk_delete", 403),
                                   (alice_id, "mark_done", 303)]:
            alice.submit(POLICY, "bulk", code, bulk_action=action, **{"selected_" + task: "1"})
        alice.request("/admin/sessions/")
        audit = "/api/politique/audit/?model=vr_admin_group_changes"
        alice.request(audit, 403, headers=session_bearer(alice))
        root.submit(GROUPS, "grant", key="team", target="vr_admin_audit.view", revision=4)
        alice.request("/admin/audit/")
        metadata = alice.request(audit, headers=session_bearer(alice))
        assert "vr_admin_group_changes" in metadata and "Préparation" not in metadata and "tasks.update" not in metadata
        alice.request(GROUPS, 403)
        fresh = Admin(number)
        fresh.login("alice")
        fresh.submit("/admin/logout/", "logout")
        alice.submit("/admin/sessions/", "revoke_others")
        root.submit(GROUPS, "remove", key="team", target="alice", revision=5)
        alice.request(POLICY, 403)
        alice.request("/admin/audit/", 403)
        alice.request(API, 403, headers=session_bearer(alice))
        alice.request(POLICY + "export.csv", 403)
        alice.submit(POLICY, "bulk", 403, bulk_action="mark_done", **{"selected_" + alice_id: "1"})
        root.submit(GROUPS, "create", key="extra", target="Extra")
        root.submit(GROUPS, "add", key="extra", target="alice", revision=1)
        root.submit(GROUPS, "grant", key="extra", target="tasks.view", revision=2)
        root.submit(GROUPS, "rename", key="extra", target="<Équipe>", revision=3)
        assert "&lt;Équipe&gt;" in root.request(GROUPS + "?key=extra")
        alice.request(POLICY)
        deletion = dict(action="delete", key="extra", target="extra", revision=4, csrf=root.token)
        root.request(GROUPS, 403, dict(deletion, csrf="bad"))
        root.request(GROUPS, 403, deletion, headers={"Origin": "https://invalid.example"})
        root.request(GROUPS, 400, dict(deletion, target="team"))
        root.request(GROUPS, 409, dict(deletion, revision=3))
        root.request(GROUPS, 303, deletion)
        alice.request(POLICY, 403)
        root.request(GROUPS + "?key=extra", 404)
        root.submit(GROUPS, "create", 409, key="extra", target="Extra")
    with serve(binary, dict(env, VR_ADMIN_SYNC="1"), root):
        alice.origin = root.origin
        root.submit(GROUPS, "add", key="team", target="alice", revision=6)
        assert "Commande bob" not in alice.request(POLICY + "?q=commande")
        assert "Commande alice" in alice.request(POLICY + "?export=csv")
        alice.request(API, headers=session_bearer(alice))
        root.submit(GROUPS, "revoke", key="team", target="tasks.view", revision=7)
        alice.request(POLICY, 403)
        alice.request(API, 403, headers=session_bearer(alice))
        root.submit(GROUPS, "grant", key="team", target="tasks.view", revision=8)
    with serve(binary, dict(env, VR_ADMIN_GROUPS="schema"), root):
        root.request(GROUPS, 404)
        alice.request(POLICY, 403)


with tempfile.TemporaryDirectory() as directory:
    run(directory)
