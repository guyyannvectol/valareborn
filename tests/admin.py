"""Exercise the demo upgrade and admin on SQLite or an empty VR_DATABASE_URL."""

import os
import re
import socket
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from html import unescape
from http.cookiejar import CookieJar
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, HTTPCookieProcessor, Request, build_opener


TASKS = "/admin/"
PROJECTS = "/admin/projects/"
TAGS = "/admin/tags/"
LOGIN = "/admin/login/"
PASSWORD = "ValaReborn test password"
MISSING = 9223372036854775807


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Admin:
    def __init__(self, port):
        self.origin = f"http://localhost:{port}"
        self.opener = build_opener(NoRedirect(), HTTPCookieProcessor(CookieJar()))

    def request(self, path, expected=200, data=None, *, headers=None, location=None):
        body = data if data is None or isinstance(data, bytes) else urlencode(data).encode()
        request = Request(self.origin + path, body, {"Origin": self.origin, **(headers or {})})
        try:
            response = self.opener.open(request, timeout=3)
        except HTTPError as error:
            response = error
        with response:
            html = response.read().decode()
            assert response.code == expected, (path, response.code, expected, html[:300])
            if location is not None:
                assert response.headers["Location"] == location
            return html

    def login(self, username):
        self.request(LOGIN, 303, {
            "username": username, "password": PASSWORD, "csrf": csrf(self.request(LOGIN)),
        })
        self.token = csrf(self.request(TASKS))

    def wait(self, process=None, timeout=5):
        deadline = time.monotonic() + timeout
        while True:
            try:
                with self.opener.open(self.origin + "/", timeout=3) as response:
                    return response.read().decode()
            except URLError as error:
                if isinstance(error, HTTPError) and error.code not in (502, 503, 504):
                    raise
                if (process is not None and process.poll() is not None) or time.monotonic() >= deadline:
                    raise
                time.sleep(0.05)

    def submit(self, path, action, expected=303, **fields):
        self.request(path, expected, {"csrf": self.token, "action": action, **fields})


def csrf(html):
    return re.search(r'name="csrf" value="([^"]+)"', html)[1]


def ids(html):
    return re.findall(r"<legend>#(\d+)</legend>", html)


def task_form(html, task_id):
    return re.search(rf"<legend>#{task_id}</legend>(.*?)</form>", html, re.S)[1]


def selected(html, task_id):
    return set(re.findall(r'name="related_(\d+)" value="1" checked', task_form(html, task_id)))


def session_bearer(client):
    jar = next(h.cookiejar for h in client.opener.handlers if hasattr(h, "cookiejar"))
    token = next(c.value for c in jar if c.name == "vr_session")
    return {"Authorization": f"Bearer {token}"}


@contextmanager
def serve(binary, env, admin):
    with subprocess.Popen([binary, "serve"], env=env, stdout=subprocess.DEVNULL) as process:
        try:
            admin.wait(process)
            yield
        finally:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


def run(previous, current, env, port):
    def command(binary, *args, password=False):
        subprocess.run([binary, *args], env=env, check=True,
                       input=PASSWORD + "\n" if password else "", text=True, stdout=subprocess.DEVNULL)

    command(previous, "account", "bootstrap", "admin", password=True)
    command(previous, "account", "create", "editor", password=True)
    for permission in ("tasks.view", "tasks.update"):
        command(previous, "account", "grant", "editor", permission)

    admin = Admin(port)
    with serve(previous, env, admin):
        admin.login("admin")
        admin.submit(PROJECTS, "create", field_name="Refonte")
        project, = ids(admin.request(PROJECTS))
        legacy_fields = {"field_title": "Tâche existante", "field_done": "1", "field_project_id": project}
        admin.submit(TASKS, "create", **legacy_fields)
        legacy, = ids(admin.request(TASKS))

    command(current, "migrate")
    command(current, "migrate")
    with serve(current, env, admin):
        # The session, project link, title and status survive the upgrade.
        old = admin.request(TASKS + "?column=project_id.title&value=Refonte&order=project_id.title")
        assert ids(old) == [legacy] and "Tâche existante" in old and 'value="1" selected' in old
        assert selected(old, legacy) == set()
        admin.submit(TAGS, "create", field_name="Urgent <équipe>")
        urgent, = ids(admin.request(TAGS))
        admin.submit(TAGS, "create", field_name="Client")
        client, _ = ids(admin.request(TAGS))
        admin.submit(TAGS, "update", id=client, field_name="Client A")
        tagged = {"related": "1", f"related_{urgent}": "1", f"related_{client}": "1"}
        admin.submit(TASKS, "update", id=legacy, **legacy_fields, **tagged)
        page = admin.request(TASKS)
        assert selected(page, legacy) == {urgent, client}
        assert "Étiquettes : Urgent &lt;équipe&gt;, Client A" in page

        invalid = {"related": "1", f"related_{client}": "1", f"related_{MISSING}": "1"}
        task_fields = {**legacy_fields, "field_title": "Nouvelle tâche"}
        admin.submit(TASKS, "create", 409, **task_fields, **invalid)
        admin.submit(TASKS, "update", 409, id=legacy, **task_fields, **invalid)
        page = admin.request(TASKS)
        assert ids(page) == [legacy] and "Nouvelle tâche" not in page
        assert selected(page, legacy) == {urgent, client}

        editor = Admin(port)
        editor.login("editor")
        assert 'name="related_id"' not in editor.request(TASKS)
        editor.request(TAGS, 403)
        editor.request(TASKS + f"?related_id={urgent}", 403)
        editor.submit(TASKS, "update", 403, id=legacy, **legacy_fields, **tagged)
        editor.submit(TASKS, "update", id=legacy, **legacy_fields)
        admin.submit(TASKS, "update", 403, csrf="invalid", id=legacy, related="1", **legacy_fields)
        assert selected(admin.request(TASKS), legacy) == {urgent, client}
        command(current, "account", "grant", "editor", "tags.view")
        assert selected(editor.request(TASKS + f"?related_id={urgent}"), legacy) == {urgent, client}
        editor.submit(TASKS, "create", 403, **task_fields, **tagged)
        editor.submit(TAGS, "update", 403, id=client, field_name="Interdit")

        for _ in range(20):
            admin.submit(TASKS, "create", **task_fields, **tagged)
        admin.submit(TASKS, "create", **task_fields)
        untagged = ids(admin.request(TASKS))[0]
        first = admin.request(TASKS + f"?related_id={urgent}&column=project_id.title&value=Refonte"
                              "&order=project_id.title&direction=asc")
        next_url = unescape(re.search(r'href="(\?offset=20[^"]*)">Suivant', first)[1])
        assert f"related_id={urgent}" in next_url
        assert "column=project_id.title" in next_url and "order=project_id.title&direction=asc" in next_url
        second = admin.request(TASKS + next_url)
        first_ids = ids(first)
        assert len(first_ids) == len(set(first_ids)) == 20
        assert ids(second) == [legacy] and legacy not in first_ids and untagged not in first_ids
        assert admin.request(TASKS + f"?related_id={MISSING}").count("<legend>#") == 0

        editor.submit(TASKS, "update", id=legacy, related="1", **legacy_fields)
        assert selected(admin.request(TASKS + "?column=id&value=" + legacy), legacy) == set()
        admin.submit(TAGS, "delete", id=urgent)
        assert ids(admin.request(TASKS + f"?related_id={urgent}")) == []
        newest = first_ids[0]
        assert selected(admin.request(TASKS), newest) == {client}
        admin.submit(TASKS, "delete", id=newest)
        assert ids(admin.request(TAGS)) == [client]
        assert newest not in ids(admin.request(TASKS + f"?related_id={client}"))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(f"Usage : {sys.argv[0]} DEMO_V4 DEMO_ACTUELLE")
    with tempfile.TemporaryDirectory() as directory, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.close()
        env = {**os.environ, "PORT": str(port), "VR_SQLITE": str(Path(directory) / "demo.sqlite")}
        env.pop("VR_ORIGIN", None)
        env.pop("VR_BIND_ALL", None)
        run(*(Path(arg).resolve() for arg in sys.argv[1:]), env, port)
    print("Migration v4 et parcours admin : OK")
