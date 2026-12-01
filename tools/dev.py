"""Supervise an incremental Meson build and an isolated development worker."""

import fcntl
import filecmp
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
import time
import uuid


POLL_SECONDS = 0.1
SETTLE_SECONDS = 0.25


def inputs(source, css_path):
    paths = [source / name for name in ("meson.build", "meson_options.txt", "meson.options")]
    paths.extend(source.glob("*.vala"))
    for directory in ("src", "examples", "web", "pages"):
        for root, dirs, files in os.walk(source / directory):
            dirs[:] = [name for name in dirs if not name.startswith(".")]
            paths.extend(Path(root) / name for name in files
                         if not name.startswith(".") and not name.endswith(("~", ".bak", ".tmp")))
    result = {}
    for path in paths:
        if path == css_path:
            continue  # CSS is served directly and never starts a build.
        try:
            stat = path.stat()
        except FileNotFoundError:
            continue  # An editor can replace a file between the directory scan and stat.
        result[path] = (stat.st_mtime_ns, stat.st_ctime_ns, stat.st_ino, stat.st_size)
    return result


def replace(path, data):
    temporary = path.with_suffix(".new")
    temporary.write_bytes(data)
    temporary.replace(path)


def stop(process):
    if process is None or process.poll() is not None:
        return
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        process.wait(timeout=2)
    except subprocess.TimeoutExpired:
        os.killpg(process.pid, signal.SIGKILL)
        process.wait()


class Supervisor:
    def __init__(self, source, build, session, target="valareborn-demo"):
        self.source = source
        self.build = build
        self.session = session
        self.target = target
        self.css_path = source / "web" / "style.css" if target == "valareborn-demo" else None
        self.worker = None
        self.revision = None
        self.css = None
        self.error = None
        self.environment = dict(os.environ)
        self.environment.setdefault("PORT", "8082" if target == "valareborn-demo" else "8080")

    def inputs(self):
        return inputs(self.source, self.css_path)

    def publish(self):
        replace(self.session / "status.json", json.dumps({
            "revision": self.revision, "css": self.css, "error": self.error,
        }).encode())

    def refresh_css(self):
        if self.css_path is None:
            return
        try:
            data = self.css_path.read_bytes()
        except FileNotFoundError:
            return
        digest = hashlib.sha256(data).hexdigest()
        if digest != self.css:
            replace(self.session / "style.css", data)
            self.css = digest
            self.publish()

    def compile(self, expected, clean):
        command = ["meson", "compile", "-C", str(self.build)]
        actions = [["--clean"], [self.target]] if clean else [[self.target]]
        for args in actions:
            with tempfile.TemporaryFile() as log:
                process = subprocess.Popen(command + args, stdout=log, stderr=subprocess.STDOUT,
                                           start_new_session=True)
                changed = False
                try:
                    while process.poll() is None:
                        self.refresh_css()
                        changed |= self.inputs() != expected
                        time.sleep(POLL_SECONDS)
                finally:
                    stop(process)
                log.seek(0)
                output = log.read().decode(errors="replace")
                print(output, end="", flush=True)
                if changed or self.inputs() != expected:
                    return False, None
                if process.returncode:
                    return True, output[-16000:] or f"Meson : code {process.returncode}"
        return True, None

    def start_worker(self, revision):
        directory = self.session / revision
        ready = directory / "ready"
        ready.unlink(missing_ok=True)
        command = [str(directory / self.target)]
        if self.target == "valareborn-demo":
            command.extend(["dev-worker", str(self.session), revision])
        environment = {**self.environment, "VR_DEV_SESSION": str(self.session), "VR_DEV_REVISION": revision}
        self.worker = subprocess.Popen(command, env=environment, start_new_session=True)
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            status = self.worker.poll()
            if status is not None:
                raise RuntimeError(f"le serveur a quitté (code {status})")
            if ready.exists():
                return
            time.sleep(0.025)
        raise RuntimeError("le serveur n’a pas confirmé son démarrage")

    def activate(self, expected):
        executable = self.build / self.target
        previous = self.revision
        if previous and filecmp.cmp(executable, self.session / previous / executable.name, shallow=False):
            self.error = None
            self.publish()
            return True
        revision = uuid.uuid4().hex
        directory = self.session / revision
        directory.mkdir()
        shutil.copy2(executable, directory)
        if self.inputs() != expected:
            shutil.rmtree(directory)
            return False

        stop(self.worker)
        startup_error = None
        try:
            self.start_worker(revision)
        except (RuntimeError, OSError) as error:
            if previous is None:
                raise
            startup_error = f"Démarrage de la nouvelle version impossible : {error}. Voir le terminal."
            print(startup_error, flush=True)
        # The candidate has bound the port but cannot answer HTTP yet. An
        # input saved during startup must not make this candidate visible.
        superseded = self.inputs() != expected
        if superseded and previous is None and not startup_error:
            stop(self.worker)
            shutil.rmtree(directory)
            return False
        if startup_error or superseded:
            stop(self.worker)
            shutil.copy2(self.session / previous / executable.name, directory)
            self.start_worker(revision)
            if startup_error:
                self.error = startup_error
        else:
            self.error = None
        self.revision = revision
        self.publish()
        (directory / "published").touch()
        if previous is not None:
            shutil.rmtree(self.session / previous)
            print("Version active : rechargement des pages et réinitialisation des circuits serveur.",
                  flush=True)
        return not superseded

    def run(self):
        observed = self.inputs()
        attempted = None
        last_change = time.monotonic()
        clean = False
        self.refresh_css()
        # The launcher itself came from an existing build. Keep serving it even
        # if the sources already contain an error when dev starts.
        if (self.build / self.target).is_file():
            self.activate(observed)
        while True:
            current = self.inputs()
            if current != observed:
                observed, last_change = current, time.monotonic()
            self.refresh_css()
            if observed != attempted and time.monotonic() - last_change >= SETTLE_SECONDS:
                print("Compilation de développement…", flush=True)
                settled, error = self.compile(observed, clean)
                if settled and error:
                    self.error = error
                    self.publish()
                    if self.revision is None:
                        print("En attente d’une première compilation réussie.", flush=True)
                elif settled:
                    settled = self.activate(observed)
                if settled:
                    attempted, clean = observed, False
                else:
                    # Ninja may have written an output after a concurrent input edit. Rebuild
                    # from clean outputs before publishing anything from this interrupted batch.
                    attempted, clean = None, True
                    observed, last_change = self.inputs(), time.monotonic()
                    print("Compilation dépassée par une sauvegarde ; nouvelle tentative.", flush=True)
            time.sleep(POLL_SECONDS)


def interrupt(_signal, _frame):
    raise KeyboardInterrupt


def main():
    build = Path(__file__).resolve().parent
    info = json.loads((build / "meson-info" / "meson-info.json").read_text())
    source = Path(info["directories"]["source"])
    signal.signal(signal.SIGTERM, interrupt)
    with (build / ".valareborn-dev.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("une session dev utilise déjà ce dossier de build") from None
        with tempfile.TemporaryDirectory(prefix=".valareborn-dev-", dir=build) as session:
            supervisor = Supervisor(source, build, Path(session))
            try:
                supervisor.run()
            finally:
                stop(supervisor.worker)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
    except (OSError, RuntimeError) as error:
        raise SystemExit(f"ValaReborn dev : {error}") from None
