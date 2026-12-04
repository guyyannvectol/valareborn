"""Exercise native HTML form submissions and persistence through HTTP."""

import os
import socket
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

from admin import Admin, LOGIN, PASSWORD, TAGS, TASKS, csrf, ids, serve


DEMO = "/demo/formulaire/"
TITLE = 'Été 東京 🌱 <b>"A+B & C"</b>'
ESCAPED_TITLE = "Été 東京 🌱 &lt;b&gt;&quot;A+B &amp; C&quot;&lt;/b&gt;"


def demo_forms(client):
    page = client.request(DEMO)
    assert '<form method="post" action="/demo/formulaire/" enctype="multipart/form-data">' in page
    assert "<script" not in page

    page = client.request(DEMO, 422, {"titre": TITLE, "quantite": "2,5", "suivi": "<oui>"})
    assert f'name="titre" value="{ESCAPED_TITLE}"' in page
    assert 'name="quantite" value="2,5"' in page
    assert '<option value="&lt;oui&gt;" selected>&lt;oui&gt;</option>' in page
    assert "Valeur invalide pour Quantité" in page and "Valeur invalide pour Suivi demandé" in page
    assert TITLE not in page

    empty = client.request(DEMO, 422, b"")
    for label in ("Titre", "Quantité", "Suivi demandé"):
        assert f"Champ obligatoire : {label}" in empty
    assert "Champ obligatoire : Note" not in empty
    invalid = client.request(DEMO, 422, {"titre": TITLE, "quantite": "0", "suivi": "0"})
    assert "La quantité doit être positive." in invalid
    overflow = client.request(DEMO, 422, {"titre": TITLE, "quantite": "9223372036854775808", "suivi": "0"})
    assert "Valeur invalide pour Quantité" in overflow
    rule = client.request(DEMO, 422, {"titre": TITLE, "quantite": "1", "suivi": "1"})
    assert "Ajoutez une note si vous demandez un suivi." in rule

    fields = {"titre": f"  {TITLE}  ", "quantite": " +0042 ", "suivi": "0"}
    preview = client.request(DEMO, data=fields, headers={
        "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
    })
    assert f"<dd>{ESCAPED_TITLE}</dd>" in preview and TITLE not in preview
    assert "<dd>42</dd>" in preview and "<dd>Non</dd>" in preview and "<dd>—</dd>" in preview
    assert "Aucune donnée enregistrée." in preview
    assert "<dd>—</dd>" in client.request(DEMO, data={**fields, "note": ""})
    preview = client.request(DEMO, data="titre=Déjà&quantite=1&suivi=1&note=a%3Db%26c".encode())
    assert "<dd>Déjà</dd>" in preview and "<dd>Oui</dd>" in preview and "<dd>a=b&amp;c</dd>" in preview
    assert ESCAPED_TITLE not in client.request(DEMO)

    for body in (b"titre=a&%74itre=b", b"x=1&x=2", b"titre=%GG", b"titre=%FF", b"titre=%00", b"titre=a\0"):
        client.request(DEMO, 400, body)
    client.request(DEMO, 415, b"x=1", headers={"Content-Type": "application/x-www-form-urlencoded; charset=latin1"})
    json_headers = {"Content-Type": "application/json"}
    preview = client.request(DEMO, data=b'{"titre":"JSON","quantite":4,"suivi":false}', headers=json_headers)
    assert "<dd>JSON</dd>" in preview and "<dd>4</dd>" in preview
    for body in (b"x=1", b'{"a":1,"a":2}', b'{"a":{}}', b'{"a":"nul\\u0000"}', b'{"a":1} {"b":2}',
                 b"{'a':1}", b'{/*comment*/"a":1}', b'{"a":01}', b'{"a":1,}'):
        client.request(DEMO, 400, body, headers=json_headers)
    multipart = (
        b'--vr-test\r\nContent-Disposition: form-data; name="titre"\r\n\r\nMultipart\r\n'
        b'--vr-test\r\nContent-Disposition: form-data; name="quantite"\r\n\r\n2\r\n'
        b'--vr-test\r\nContent-Disposition: form-data; name="suivi"\r\n\r\n0\r\n'
        b'--vr-test\r\nContent-Disposition: form-data; name="document"; filename="<test>.bin"\r\n'
        b'Content-Type: application/octet-stream\r\n\r\n\x00\xff\r\n'
    )
    multipart_headers = {"Content-Type": "multipart/form-data; boundary=vr-test"}
    preview = client.request(DEMO, data=multipart + b'--vr-test--\r\n', headers=multipart_headers)
    assert "<dd>Multipart</dd>" in preview and "&lt;test&gt;.bin (2 octets)" in preview
    client.request(DEMO, 400, multipart + multipart + b'--vr-test--\r\n', headers=multipart_headers)
    client.request(DEMO, 400, b"x=1", headers={"Content-Type": "multipart/form-data"})
    prefix = b"titre=A&quantite=1&suivi=0&extra="
    limit = prefix + b"x" * (65536 - len(prefix))
    assert "<h2>Aperçu</h2>" in client.request(DEMO, data=limit)
    client.request(DEMO, 413, limit + b"x")


def admin_forms(owner, port, database):
    fields = {"action": "create", "field_title": TITLE, "field_done": "1"}
    visitor = Admin(port)
    visitor.request(TASKS, 303, fields, location=LOGIN)
    reader = Admin(port)
    reader.login("reader")
    reader.request(TASKS, 403, {**fields, "csrf": reader.token})
    assert ids(owner.request(TASKS)) == []

    owner.request(TASKS, 403, fields)
    authorized = {**fields, "csrf": owner.token}
    owner.request(TASKS, 403, {**authorized, "csrf": "invalid"})
    owner.request(TASKS, 403, authorized, headers={"Origin": "https://example.invalid"})
    owner.request(TASKS, 400, [*authorized.items(), ("csrf", "other")])
    owner.request(TASKS, 400, [*authorized.items(), ("field_title", "Autre titre")])

    owner.submit(TAGS, "create", field_name="Étiquette")
    tag, = ids(owner.request(TAGS))
    invalid = owner.request(TASKS, 400, {
        **authorized, "field_done": "<invalide>", "field_project_id": "0",
        "related": "1", f"related_{tag}": "1",
    })
    assert f'name="field_title" value="{ESCAPED_TITLE}"' in invalid and TITLE not in invalid
    assert '<option value="&lt;invalide&gt;" selected>&lt;invalide&gt;</option>' in invalid
    assert f'name="related_{tag}" value="1" checked' in invalid
    assert "Valeur invalide pour Terminée" in invalid and "Valeur invalide pour Projet" in invalid
    missing = owner.request(TASKS, 400, {"action": "create", "csrf": owner.token})
    assert "Champ obligatoire : Titre" in missing and "Champ obligatoire : Terminée" in missing
    owner.request(TASKS, 400, {**authorized, "field_title": "界" * 201})
    assert ids(owner.request(TASKS)) == []

    owner.request(TASKS, 303, authorized, location=TASKS)
    assert ESCAPED_TITLE in owner.request(TASKS)
    with sqlite3.connect(database) as db:
        assert db.execute("SELECT title, done, project_id FROM tasks").fetchall() == [(TITLE, 1, None)]
        assert db.execute("SELECT count(*) FROM task_tags").fetchone() == (0,)

    scoped = "/admin/etiquette-personnelle/"
    assert ids(owner.request(scoped)) == []
    owner.submit(scoped, "update", 404, id=str(tag), field_name="admin")
    owner.submit(scoped, "create", 403, field_name="autre")
    owner.submit(scoped, "create", field_name="admin")
    personal, = ids(owner.request(scoped))
    owner.submit(scoped, "update", 403, id=str(personal), field_name="autre")
    owner.submit(scoped, "update", id=str(personal), field_name="admin")
    owner.submit(scoped, "delete", id=str(personal))
    assert ids(owner.request(scoped)) == []
    with sqlite3.connect(database) as db:
        assert db.execute("SELECT actor, model, action, record_id FROM vr_admin_audit ORDER BY id").fetchall() == [
            ("admin", "tags", action, int(personal)) for action in ("create", "update", "delete")
        ]


def run(binary, env, port):
    def account(*args, password=None):
        subprocess.run([binary, "account", *args], env=env, check=True,
                       input=password, text=True, stdout=subprocess.DEVNULL)

    account("bootstrap", "admin", password=PASSWORD + "\n")
    account("create", "reader", password=PASSWORD + "\n")
    account("grant", "reader", "tasks.view")
    owner = Admin(port)
    with serve(binary, env, owner):
        demo_forms(owner)
        owner.login("admin")
        admin_forms(owner, port, env["VR_SQLITE"])


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(f"Usage : {sys.argv[0]} DEMO")
    with tempfile.TemporaryDirectory() as directory, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.close()
        env = {**os.environ, "PORT": str(port), "VR_SQLITE": str(Path(directory) / "demo.sqlite")}
        for variable in ("VR_ORIGIN", "VR_BIND_ALL", "VR_DATABASE_URL", "VR_REDIS_HOST", "VR_DB_WORKERS", "VR_DB_QUEUE"):
            env.pop(variable, None)
        run(Path(sys.argv[1]).resolve(), env, port)
