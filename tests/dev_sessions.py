"""Check that an interrupted development supervisor leaves nothing behind."""

from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time


def wait_gone(dev, pid, timeout=5.0):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not dev._running(pid):
            return True
        time.sleep(0.02)
    return False


def check_worker_dies_with_supervisor(dev, tools):
    script = (
        "import os, subprocess, sys\n"
        f"sys.path.insert(0, {str(tools)!r})\n"
        "import dev\n"
        "parent = os.getpid()\n"
        "worker = subprocess.Popen(['/bin/sleep', '30'], start_new_session=True,\n"
        "                          preexec_fn=lambda: dev._worker_preexec(parent))\n"
        "print(worker.pid, flush=True)\n"
        "os._exit(0)\n"
    )
    output = subprocess.run([sys.executable, "-c", script], capture_output=True,
                            check=True, text=True, timeout=10)
    pid = int(output.stdout.strip())
    assert wait_gone(dev, pid), "le worker a survécu à la mort de son superviseur"


def check_stale_session_cleanup(dev, directory):
    build = Path(directory) / "cleanup"
    build.mkdir()
    session = build / f"{dev.SESSION_PREFIX}orphan"
    revision = session / "revision"
    revision.mkdir(parents=True)
    worker = revision / "vr-app"
    shutil.copy2("/bin/sleep", worker)
    process = subprocess.Popen([str(worker), "30"], start_new_session=True)
    try:
        with dev.locked_build(build):
            assert not session.exists(), "le dossier de session orphelin n’a pas été supprimé"
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            raise AssertionError("le worker orphelin n’a pas été arrêté") from None
        assert process.returncode == -15, process.returncode
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()


def check_lock(dev, directory):
    build = Path(directory) / "lock"
    with dev.locked_build(build):
        try:
            with dev.locked_build(build):
                raise AssertionError("une deuxième session a démarré sur le même build")
        except RuntimeError as error:
            assert "utilise déjà ce dossier de build" in str(error)


def main():
    tools = Path(sys.argv[1]) / "tools"
    sys.path.insert(0, str(tools))
    import dev

    if not sys.platform.startswith("linux"):
        print("sessions de développement : test réservé à Linux")
        return 77
    with tempfile.TemporaryDirectory(prefix="vr-dev-sessions-") as directory:
        check_worker_dies_with_supervisor(dev, tools)
        check_stale_session_cleanup(dev, directory)
        check_lock(dev, directory)
    return 0


if __name__ == "__main__":
    sys.exit(main())
