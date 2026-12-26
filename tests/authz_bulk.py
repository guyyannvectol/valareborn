"""Exercise transversal AccessPolicy (HTTP + Admin) and bulk actions with individual audit logging."""

import json
import os
import re
import socket
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

from admin import Admin, PASSWORD, PROJECTS, TASKS, ids, serve


POLICY_ADMIN = "/admin/taches-politique/"
POLICY_API = "/api/politique/taches/"


def session_bearer(client):
    jar = next(h.cookiejar for h in client.opener.handlers if hasattr(h, "cookiejar"))
    token = next(c.value for c in jar if c.name == "vr_session")
    return {"Authorization": f"Bearer {token}"}


def audit_entries(env, actor=None):
    sql = "SELECT actor, model, action, record_id FROM vr_admin_audit"
    if actor is not None:
        sql += f" WHERE actor = '{actor}'"
    sql += " ORDER BY id ASC"
    if env.get("VR_DATABASE_URL"):
        raw = subprocess.check_output(
            ["psql", "-XqAt", "-F", "\t", "-d", env["VR_DATABASE_URL"], "-c", sql],
            text=True,
        ).strip()
        return [tuple(line.split("\t")) for line in raw.splitlines() if line]
    with sqlite3.connect(env["VR_SQLITE"]) as db:
        return [(a, m, act, str(rid)) for a, m, act, rid in db.execute(sql).fetchall()]


def run(binary, env, port):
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
    for perm in ("tasks.view", "tasks.update", "tasks.delete"):
        account("grant", "alice", perm)
    for perm in ("tasks.view", "tasks.update"):
        account("grant", "bob", perm)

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

        admin.submit(TASKS, "create", field_title="Alice 1", field_done="0", field_project_id=proj_alice)
        admin.submit(TASKS, "create", field_title="Alice 2", field_done="0", field_project_id=proj_alice)
        admin.submit(TASKS, "create", field_title="Bob 1", field_done="0", field_project_id=proj_bob)

        all_tasks = admin.request(TASKS)
        task_ids = ids(all_tasks)
        assert len(task_ids) == 3
        bob_task, alice_task_2, alice_task_1 = task_ids

        alice.login("alice")
        bob.login("bob")

        # 1. Shared AccessPolicy on HTTP API routes (/api/politique/taches/ and /{id}/).
        anon.request(POLICY_API, 401)
        anon.request(f"{POLICY_API}{alice_task_1}/", 401)

        alice_headers = session_bearer(alice)
        bob_headers = session_bearer(bob)
        admin_headers = session_bearer(admin)

        alice_api = json.loads(alice.request(POLICY_API, 200, headers=alice_headers))
        assert [str(item["id"]) for item in alice_api] == [alice_task_1, alice_task_2]
        assert all(not item["done"] for item in alice_api)
        alice.request(f"{POLICY_API}{alice_task_1}/", 200, headers=alice_headers)
        alice.request(f"{POLICY_API}{bob_task}/", 403, headers=alice_headers)

        admin_api = json.loads(admin.request(POLICY_API, 200, headers=admin_headers))
        assert len(admin_api) == 3

        # 2. Shared AccessPolicy on Admin (/admin/taches-politique/) with bulk actions.
        alice_html = alice.request(POLICY_ADMIN, 200)
        assert ids(alice_html) == [alice_task_2, alice_task_1]
        assert 'id="vr-bulk-form"' in alice_html
        assert 'value="mark_done"' in alice_html and 'value="bulk_delete"' in alice_html
        assert f'name="selected_{alice_task_1}"' in alice_html
        assert f'name="selected_{bob_task}"' not in alice_html

        # Bob lacks tasks.delete so bulk_delete is hidden and rejected.
        bob_html = bob.request(POLICY_ADMIN, 200)
        assert ids(bob_html) == [bob_task]
        assert 'value="mark_done"' in bob_html and 'value="bulk_delete"' not in bob_html

        # 3. Bulk mark_done by Alice on her two tasks -> 303 + 2 individual audit entries!
        alice.submit(
            POLICY_ADMIN,
            "bulk",
            303,
            bulk_action="mark_done",
            **{f"selected_{alice_task_1}": "1", f"selected_{alice_task_2}": "1"},
        )
        alice_after = json.loads(alice.request(POLICY_API, 200, headers=alice_headers))
        assert all(item["done"] for item in alice_after)
        alice_audit = audit_entries(env, "alice")
        assert alice_audit == [
            ("alice", "tasks", "bulk:mark_done", alice_task_1),
            ("alice", "tasks", "bulk:mark_done", alice_task_2),
        ], alice_audit

        # 4. Cross-tenant tampering in bulk request: atomic fail-closed 403 (zero mutation, zero audit!).
        bob.submit(
            POLICY_ADMIN,
            "bulk",
            403,
            bulk_action="mark_done",
            **{f"selected_{bob_task}": "1", f"selected_{alice_task_1}": "1"},
        )
        bob_after_tamper = json.loads(bob.request(f"{POLICY_API}{bob_task}/", 200, headers=bob_headers))
        assert not bob_after_tamper["done"]
        assert audit_entries(env, "bob") == []

        # 5. Unauthorized bulk action (Bob lacks tasks.delete) -> 403, zero mutation.
        bob.submit(
            POLICY_ADMIN,
            "bulk",
            403,
            bulk_action="bulk_delete",
            **{f"selected_{bob_task}": "1"},
        )
        assert len(json.loads(bob.request(POLICY_API, 200, headers=bob_headers))) == 1

        # 6. Validation errors: empty selection (400), unknown bulk action (400), missing record (404), bad CSRF (403).
        alice.submit(POLICY_ADMIN, "bulk", 400, bulk_action="mark_done")
        alice.submit(POLICY_ADMIN, "bulk", 400, bulk_action="unknown", **{f"selected_{alice_task_1}": "1"})
        alice.submit(POLICY_ADMIN, "bulk", 404, bulk_action="bulk_delete",
                     **{f"selected_{alice_task_1}": "1", "selected_999999": "1"})
        assert len(json.loads(alice.request(POLICY_API, 200, headers=alice_headers))) == 2  # Rolled back atomically!
        alice.submit(POLICY_ADMIN, "bulk", 403, csrf="invalid", bulk_action="bulk_delete",
                     **{f"selected_{alice_task_1}": "1"})

        # 7. Authorized bulk_delete by Alice removes selected row and logs audit entry.
        alice.submit(
            POLICY_ADMIN,
            "bulk",
            303,
            bulk_action="bulk_delete",
            **{f"selected_{alice_task_1}": "1"},
        )
        assert [str(item["id"]) for item in json.loads(alice.request(POLICY_API, 200, headers=alice_headers))] == [alice_task_2]
        assert audit_entries(env, "alice")[-1] == ("alice", "tasks", "bulk:bulk_delete", alice_task_1)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(f"Usage : {sys.argv[0]} DEMO")
    with tempfile.TemporaryDirectory() as directory, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.close()
        env = {
            **os.environ,
            "PORT": str(port),
            "VR_SQLITE": str(Path(directory) / "demo.sqlite"),
            "VR_DATABASE_URL": os.environ.get("VR_TEST_AUTHZ_POSTGRES", ""),
        }
        for variable in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
            env.pop(variable, None)
        run(Path(sys.argv[1]).resolve(), env, port)
    print("Autorisation transversale et actions groupées admin : OK")
