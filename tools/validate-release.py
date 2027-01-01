#!/usr/bin/env python3
"""Validate a release from Git, a source archive, or a Debian package."""

import argparse
from contextlib import contextmanager
from functools import cache, partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import shlex
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
from threading import Thread
import time
import traceback
from urllib.parse import quote


ROOT = Path(__file__).resolve().parents[1]
PYTHON = sys.executable
LEGACY_REVISION = "67852a104ba9ff4096d67f70b8715fbd14dc88b4"
# Do not reuse local app settings, databases, libpq credentials, or Compose projects.
ENV = {key: value for key, value in os.environ.items()
       if not key.startswith(("VR_", "PG", "COMPOSE_", "VALAREBORN_", "PYTHON"))
       and key not in {"NODE_PATH", "PORT", "POSTGRES_PASSWORD"}}
ENV["PYTHONDONTWRITEBYTECODE"] = "1"
WASI = str(Path(os.environ.get("WASI_SYSROOT", "/usr")).resolve())


def run(*args, env=ENV, timeout=300, **kwargs):
    print("+", shlex.join(map(str, args)), flush=True)
    return subprocess.run(args, env=env, timeout=timeout, check=True, **kwargs)


def output(*args, **kwargs):
    return run(*args, stdout=subprocess.PIPE, text=True, **kwargs).stdout.strip()


def snapshot(work, revision):
    source = work / "source"
    source.mkdir(parents=True)
    archive = work / "source.tar"
    run("git", "-C", ROOT, "archive", "-o", archive, revision)
    run("tar", "-xf", archive, "-C", source)
    archive.unlink()
    return source


def free_port():
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        return listener.getsockname()[1]


def native_tools(work):
    # Expose only native GCC build tools, even on machines with Git or Clang/LLD installed.
    native = work / "native-bin"
    native.mkdir()
    for tool in ("gcc", "as", "ld", "ar", "strip", "rm", "ninja", "pkg-config", "valac",
                 "glib-compile-resources"):
        path = shutil.which(tool)
        if path is None:
            raise RuntimeError(f"Outil natif absent : {tool}")
        (native / tool).symlink_to(Path(path).absolute())
    (native / "python3").symlink_to(PYTHON)
    meson = shutil.which("meson")
    if meson is None:
        raise RuntimeError("Outil natif absent : meson")
    (native / "meson").symlink_to(Path(meson).absolute())
    home = work / "home"
    home.mkdir()
    env = {"PATH": str(native), "CC": "gcc", "HOME": str(home), "LC_ALL": "C.UTF-8",
           "PYTHONDONTWRITEBYTECODE": "1"}
    # Allow explicitly configured development packages in a non-system prefix.
    for key in ("PKG_CONFIG_PATH", "PKG_CONFIG_LIBDIR", "PKG_CONFIG_SYSROOT_DIR"):
        if key in os.environ:
            env[key] = os.environ[key]
    return Path(meson).absolute(), env


def standalone(source, work):
    meson, env = native_tools(work)
    run(PYTHON, source / "tests/standalone_app.py", source, meson, env=env, cwd=work)


def validate_archive(archive, work):
    extracted = work / "extracted"
    with tarfile.open(archive, "r:gz") as bundle:
        bundle.extractall(extracted, filter="data")
    (source,) = extracted.iterdir()
    version = (source / "VERSION").read_text(encoding="utf-8").strip()
    assert source.name == f"valareborn-{version}", source.name
    assert archive.name == f"{source.name}.tar.gz", archive.name
    assert not list(extracted.rglob(".git")), "L’archive contient des métadonnées Git"

    meson, env = native_tools(work)
    prefix = work / "prefix"
    build_dir = work / "build-server"
    run(meson, "setup", build_dir, source, "--wrap-mode=nodownload", "--prefix", prefix,
        "--bindir", "bin", "-Ddemo=disabled", "-Dtests=disabled", cwd=work, env=env)
    run(meson, "compile", "-C", build_dir, cwd=work, env=env)
    run(meson, "install", "-C", build_dir, cwd=work, env=env)
    project = json.loads(output(meson, "introspect", "--projectinfo", build_dir, cwd=work, env=env))
    cli = prefix / "bin/valareborn"
    reported = output(cli, "--version", cwd=work, env=env)
    assert reported == f"valareborn {project['version']}" == f"valareborn {version}", reported
    print(reported, flush=True)
    vim_dir = Path(output(cli, "vim-path", cwd=work, env=env))
    assert vim_dir == prefix / "share/valareborn/vim", vim_dir
    for rel in ("plugin/valareborn.vim", "lua/valareborn/init.lua", "ftdetect/valareborn.vim", "syntax/vr.vim"):
        assert (vim_dir / rel).is_file(), f"Fichier Vim manquant dans l’installation : {vim_dir / rel}"
    assert (prefix / "share/valareborn/vr-lsp.py").is_file(), "vr-lsp.py manquant dans l’installation"
    assert not (vim_dir / "test_vim_plugin.py").exists()

    app = work / "mon-app"
    pc, = prefix.rglob("valareborn.pc")
    env["PKG_CONFIG_PATH"] = os.pathsep.join(filter(None, (str(pc.parent), env.get("PKG_CONFIG_PATH"))))
    run(cli, "new", app.name, cwd=work, env=env)
    run(cli, "check", cwd=app, env=env)
    run(cli, "test", "app", "-j", "1", cwd=app, env=env)
    sys.path.insert(0, str(source / "tests"))
    from standalone_app import check_http

    check_http(app, env=env, cli=cli, reload=True)
    assert not (app / "subprojects").exists()


SUPPORTED_DEB_ARCHS = ("amd64", "arm64")


def validate_deb(package, work):
    release = dict(line.split("=", 1) for line in Path("/etc/os-release").read_text().splitlines()
                   if "=" in line)
    if release.get("ID") != "debian" or release.get("VERSION_ID", "").strip('"') != "13":
        raise RuntimeError("utilisez une instance Debian 13 propre")
    arch = output("dpkg", "--print-architecture")
    if arch not in SUPPORTED_DEB_ARCHS:
        raise RuntimeError(
            f"utilisez une instance Debian 13 amd64 ou arm64 (architecture détectée : {arch})"
        )
    if shutil.which("valareborn") or shutil.which("valac"):
        raise RuntimeError("ValaReborn et la chaîne Vala doivent être absents avant le test")

    deb_version = output("dpkg-deb", "--field", package, "Version")
    version = deb_version.replace("~", "-", 1)
    assert output("dpkg-deb", "--field", package, "Package") == "valareborn"
    assert output("dpkg-deb", "--field", package, "Architecture") == arch
    assert package.name == f"valareborn_{version}_{arch}.deb", package.name

    apt_env = {**ENV, "DEBIAN_FRONTEND": "noninteractive"}
    run("apt-get", "update", env=apt_env)
    run("apt", "install", "-y", "--no-install-recommends", package, env=apt_env, timeout=600)
    for tool in ("git", "clang", "wasm-ld"):
        assert not shutil.which(tool), f"Outil inattendu : {tool}"
    assert not list(Path("/usr/lib").glob("wasm32-wasi*/libc.a")), "Un sysroot WASI est installé"

    reported = output("valareborn", "--version")
    assert reported == f"valareborn {version}", reported
    print(reported, flush=True)
    vim_dir = Path(output("valareborn", "vim-path"))
    assert vim_dir == Path("/usr/share/valareborn/vim"), vim_dir
    for rel in ("plugin/valareborn.vim", "lua/valareborn/init.lua", "ftdetect/valareborn.vim", "syntax/vr.vim"):
        assert (vim_dir / rel).is_file(), f"Fichier Vim manquant dans le .deb : {vim_dir / rel}"
    assert Path("/usr/share/valareborn/vr-lsp.py").is_file(), "vr-lsp.py manquant dans le .deb"
    assert not (vim_dir / "test_vim_plugin.py").exists()
    assert not list(vim_dir.rglob("__pycache__"))
    doctor_report = json.loads(output("valareborn", "doctor", "--json"))
    assert doctor_report["ssr_ready"] is True and doctor_report["wasm_ready"] is False, doctor_report

    run("valareborn", "new", "mon-app", cwd=work)
    app = work / "mon-app"
    run("valareborn", "check", cwd=app, env=ENV)
    run("valareborn", "test", "app", "-j", "1", cwd=app, env=ENV)
    sys.path.insert(0, str(ROOT / "tests"))
    from standalone_app import check_http, check_recreated_project

    check_http(app, env=ENV, cli="valareborn", port=8080, reload=True)
    assert not (app / "subprojects").exists()
    pcdir = output("pkg-config", "--variable=pcfiledir", "valareborn")
    library = Path(pcdir).parent / "libvalareborn.a"
    build = app / "build"
    assert str(library) in (build / "build.ninja").read_text()

    binary = build / "vr-app"
    initial_build = binary.stat().st_mtime_ns
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 8080))
        listener.listen()
        conflict = subprocess.run(["valareborn", "run"], cwd=app, env=ENV, timeout=30,
                                  capture_output=True, text=True)
    assert conflict.returncode == 1, conflict
    assert "PORT=9000 valareborn run" in conflict.stderr, conflict.stderr
    assert binary.stat().st_mtime_ns == initial_build, "Le build existant a été recompilé"
    check_recreated_project(app, "valareborn", env=ENV)

def build(source, directory, *options):
    run("meson", "setup", directory, source, "--wrap-mode=nodownload", f"-Dwasi_sysroot={WASI}", *options)
    run("meson", "compile", "-C", directory)


@contextmanager
def postgres(directory):
    directory.mkdir(mode=0o700)
    bin_dir = Path(output("pg_config", "--bindir"))
    data = directory / "data"
    run(bin_dir / "initdb", "-D", data, "-A", "trust", "--no-locale", "-E", "UTF8")
    options = shlex.join(["-k", str(directory), "-c", "listen_addresses="])
    try:
        run(bin_dir / "pg_ctl", "-D", data, "-l", directory / "postgres.log", "-o", options, "-w", "start")
        databases = ("core", "async_admin", "admin", "public_accounts", "pilot_metrics", "admin_groups", "groups_http",
                     "authz_bulk", "jobs_media", "observability", "hardening_demo",
                     "hardening_accounts", "bench_demo", "bench_accounts")
        for name in databases:
            run(bin_dir / "createdb", "-h", directory, name)
        yield {name: f"postgresql:///{name}?host={quote(str(directory), safe='')}" for name in databases}
    finally:
        if (data / "postmaster.pid").exists():
            run(bin_dir / "pg_ctl", "-D", data, "-m", "fast", "-w", "stop")


def redis(build_dir, work):
    from admin import Admin, serve
    from async_admin import receive_text, send_text, websocket

    port = free_port()
    with subprocess.Popen(["redis-server", "--bind", "127.0.0.1", "--port", str(port),
                           "--save", "", "--appendonly", "no", "--dir", work], env=ENV) as server:
        try:
            deadline = time.monotonic() + 5
            while True:
                # Check the listener before running the existing Redis round-trip test.
                try:
                    with socket.create_connection(("127.0.0.1", port), timeout=1):
                        break
                except ConnectionRefusedError:
                    if server.poll() is not None or time.monotonic() >= deadline:
                        raise
                    time.sleep(0.05)
            run(build_dir / "core-test", "-p", "/redis/cache-round-trip",
                env={**ENV, "VR_TEST_REDIS_PORT": str(port)})
            run(build_dir / "core-test", "-p", "/redis/rate-limit-round-trip",
                env={**ENV, "VR_TEST_REDIS_PORT": str(port)})
            env = {**ENV, "VR_REDIS_HOST": "127.0.0.1", "VR_REDIS_PORT": str(port)}
            demo = build_dir / "valareborn-demo"
            first = free_port()
            with serve(demo, {**env, "PORT": str(first), "VR_SQLITE": str(work / "redis-first.sqlite")},
                       Admin(first)):
                second = free_port()
                with serve(demo, {**env, "PORT": str(second), "VR_SQLITE": str(work / "redis-second.sqlite")},
                           Admin(second)):
                    deadline = time.monotonic() + 5
                    while True:
                        result = subprocess.check_output(
                            ["redis-cli", "--raw", "-p", str(port), "PUBSUB", "NUMSUB", "vr:channels:annonces"],
                            env=ENV, timeout=2, text=True,
                        ).splitlines()
                        if result == ["vr:channels:annonces", "2"]:
                            break
                        if time.monotonic() >= deadline:
                            raise AssertionError(f"Deux abonnements Redis attendus, réponse : {result}")
                        time.sleep(0.05)

                    with (websocket(Admin(first), first, "/ws/annonces") as (sender, _),
                          websocket(Admin(second), second, "/ws/annonces") as (_, receiver)):
                        message = "Validation Redis : été".encode()
                        send_text(sender, message)
                        assert receive_text(receiver) == message
        finally:
            server.terminate()
            server.wait(timeout=5)


@cache
def install_chromium(work, *, install_deps):
    npm = work / "browser"
    run("npm", "install", "--prefix", npm, "--no-save", "--no-audit", "--no-fund", "playwright-core@1.65.1")
    options = ["--with-deps"] if install_deps else []
    run(npm / "node_modules/.bin/playwright-core", "install", *options, "chromium", timeout=900)
    return {"NODE_PATH": str(npm / "node_modules")}


def browser(source, demo, work, *, install_deps):
    from admin import Admin, serve

    chromium = install_chromium(work, install_deps=install_deps)
    run(PYTHON, source / "tests/public_accounts.py", demo.parent / "valareborn-accounts",
        env={**ENV, **chromium, "VR_ACCOUNTS_BROWSER": "1"})
    exported = work / "export"
    run(demo, "export", exported, cwd=work)
    port = free_port()
    env = {**ENV, "PORT": str(port), "VR_SQLITE": str(work / "browser.sqlite"), "VR_ADMIN_GROUPS": "1"}
    password = secrets.token_hex(18)
    run(demo, "account", "bootstrap", "admin", env=env, input=(password + "\n").encode())
    handler = partial(SimpleHTTPRequestHandler, directory=exported)
    with serve(demo, env, Admin(port)), ThreadingHTTPServer(("127.0.0.1", 0), handler) as static:
        thread = Thread(target=static.serve_forever)
        thread.start()
        try:
            run("node", source / "tests/browser.cjs", f"http://localhost:{port}",
                f"http://127.0.0.1:{static.server_port}",
                env={**ENV, **chromium, "VR_BROWSER_GROUP_PASSWORD": password})
        finally:
            static.shutdown()
            thread.join()


class NoEngine(Exception):
    pass


@contextmanager
def compose_project(source, *overrides, origin=""):
    for engine in ("docker", "podman"):
        if shutil.which(engine) and subprocess.run([engine, "info"], env=ENV, timeout=30,
                                                   stdout=subprocess.DEVNULL).returncode == 0:
            break
    else:
        raise NoEngine("aucun moteur Docker ou Podman opérationnel")

    project = f"vr-release-{secrets.token_hex(6)}"
    env = {**ENV, "POSTGRES_PASSWORD": secrets.token_hex(24), "VR_HTTP_PORT": "0", "VR_ORIGIN": origin}
    command = [engine, "compose", "-p", project, "-f", "compose.yaml"]
    for override in overrides:
        command.extend(("-f", override))
    execute = partial(run, *command, cwd=source, env=env)
    read = partial(output, *command, cwd=source, env=env)
    execute("version")
    try:
        execute("up", "-d", "--build", timeout=900)
        address = read("port", "nginx", "80")
        yield int(address.rsplit(":", 1)[1]), command, env, execute, read
    except Exception:
        subprocess.run([*command, "logs", "--no-color"], cwd=source, env=env, timeout=30)
        raise
    finally:
        execute("down", "-v", "--remove-orphans", timeout=120)


def compose(source):
    from admin import Admin, PASSWORD, TASKS
    from async_admin import increment, render_socket

    with compose_project(source) as (port, _, _, execute, read):
        admin = Admin(port)
        assert "ValaReborn" in admin.wait(timeout=30)
        execute("exec", "-T", "app", "valareborn-demo", "account", "bootstrap", "admin",
                input=PASSWORD + "\n", text=True)
        admin.login("admin")
        title = "Validation via Nginx"
        admin.submit(TASKS, "create", field_title=title, field_done="0")
        assert title in admin.request(TASKS)
        stored = read("exec", "-T", "db", "psql", "-XAt", "-U", "valareborn",
                      "-d", "valareborn", "-c", "SELECT title FROM tasks")
        assert stored == title
        with render_socket(admin, port) as circuit:
            increment(circuit)


def compose_multi_http(source, work, *, install_deps):
    from admin import Admin

    with compose_project(source, "compose.multi.yaml") as (port, _, env, _, _):
        chromium = install_chromium(work, install_deps=install_deps)
        assert "ValaReborn" in Admin(port).wait(timeout=30)
        run("node", source / "tests/multi-instance.cjs", str(port),
            cwd=source, env={**env, **chromium}, timeout=120)


def compose_multi_https(source, work, *, install_deps):
    from admin import Admin

    tls_port = free_port()
    with compose_project(source, "compose.multi.yaml", origin=f"https://127.0.0.1:{tls_port}") as (
            port, command, env, _, read):
        chromium = install_chromium(work, install_deps=install_deps)
        key, cert = work / "server.key", work / "server.crt"
        run("openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256",
            "-nodes", "-days", "1", "-subj", "/CN=127.0.0.1", "-keyout", key, "-out", cert)
        assert "ValaReborn" in Admin(port).wait(timeout=30)
        deadline = time.monotonic() + 30
        while True:
            subscribers = read("exec", "-T", "redis", "redis-cli", "--raw",
                               "PUBSUB", "NUMSUB", "vr:channels:annonces")
            if subscribers.splitlines() == ["vr:channels:annonces", "2"]:
                break
            if time.monotonic() >= deadline:
                raise AssertionError(f"Deux abonnements Redis attendus, réponse : {subscribers}")
            time.sleep(0.5)
        run("node", source / "tests/multi-instance.cjs", str(port), str(tls_port), key, cert,
            *command, cwd=source, env={**env, **chromium}, timeout=120)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    artifact = parser.add_mutually_exclusive_group()
    artifact.add_argument("--archive", type=Path,
                          help="tester uniquement l’installation et l’application SSR depuis cette archive")
    artifact.add_argument("--deb", type=Path,
                          help="installer et tester le paquet dans une instance Debian 13 propre")
    artifact.add_argument("--compose-only", action="store_true",
                          help="tester uniquement les déploiements Compose du répertoire courant")
    parser.add_argument("--allow-missing-compose", action="store_true",
                        help="ne pas échouer si aucun moteur de conteneurs n’est opérationnel")
    parser.add_argument("--install-browser-deps", action="store_true",
                        help="installer aussi les dépendances système de Chromium (sudo si nécessaire)")
    args = parser.parse_args()
    if not __debug__:
        parser.error("lancer Python sans -O : les tests utilisent assert")
    if (args.archive or args.deb) and (args.allow_missing_compose or args.install_browser_deps):
        parser.error("les options de la validation complète ne s’appliquent pas aux artefacts")
    results = []

    def step(name, action, *, blocked=False):
        if blocked:
            status, detail = "IGNORÉ", "la compilation requise a échoué"
        else:
            try:
                action()
                status, detail = "RÉUSSI", ""
            except NoEngine as error:
                status, detail = "IGNORÉ", str(error)
            except Exception as error:
                traceback.print_exc()
                status, detail = "ÉCHOUÉ", str(error)
        results.append((status, name, detail))
        print(f"{status} — {name}" + (f" : {detail}" if detail else ""), flush=True)
        return status == "RÉUSSI"

    if args.archive:
        with tempfile.TemporaryDirectory(prefix="vr-archive-") as directory:
            ok = step("Archive source : installation, SSR et formulaire sans Git ni WebAssembly",
                      lambda: validate_archive(args.archive.resolve(), Path(directory)))
        return int(not ok)

    if args.deb:
        with tempfile.TemporaryDirectory(prefix="vr-deb-") as directory:
            ok = step("Paquet Debian 13 : installation, démarrage, SSR et formulaire",
                      lambda: validate_deb(args.deb.resolve(), Path(directory)))
        return int(not ok)

    def compose_tests(source, work):
        step("Compose / Nginx : une instance", lambda: compose(source))
        step("Compose / Nginx : affinité HTTP sur deux instances", lambda: compose_multi_http(
            source, work, install_deps=args.install_browser_deps))
        step("Compose / Nginx : affinité HTTPS, Redis et arrêt sur deux instances", lambda: compose_multi_https(
            source, work, install_deps=args.install_browser_deps))

    def full_validation(work):
        source = snapshot(work, output("git", "-C", ROOT, "rev-parse", "HEAD"))
        sys.path.insert(0, str(source / "tests"))
        build_dir = work / "build"
        demo = build_dir / "valareborn-demo"
        legacy_dir = work / "v4"
        legacy = legacy_dir / "build/valareborn-demo"

        def admin_migration(dsn=""):
            run(PYTHON, source / "tests/admin.py", legacy, demo, cwd=work,
                env={**ENV, "VR_DATABASE_URL": dsn})

        def postgresql_tests():
            with postgres(work / "pg") as dsn:
                # PostgreSQL NOTICEs can fill Meson's 100-line failure excerpt
                # and hide the failing GLib test and its diagnostic on stdout.
                run("meson", "test", "-C", build_dir, "core", "async-admin", "authz-bulk", "jobs-media-i18n",
                    "observability", "migration-proposals", "public-accounts", "admin-groups", "groups-http",
                    "--verbose", env={**ENV, "VR_TEST_POSTGRES": dsn["core"],
                                             "VR_TEST_ASYNC_POSTGRES": dsn["async_admin"],
                                             "VR_TEST_AUTHZ_POSTGRES": dsn["authz_bulk"],
                                             "VR_TEST_GROUPS_POSTGRES": dsn["admin_groups"],
                                             "VR_TEST_GROUPS_HTTP_POSTGRES": dsn["groups_http"],
                                             "VR_TEST_JOBS_MEDIA_POSTGRES": dsn["jobs_media"],
                                             "VR_TEST_OBSERVABILITY_POSTGRES": dsn["observability"],
                                             "VR_ACCOUNTS_POSTGRES": dsn["public_accounts"]})
                run("meson", "test", "-C", build_dir, "pilot-metrics", "--print-errorlogs",
                    env={**ENV, "VR_ACCOUNTS_POSTGRES": dsn["pilot_metrics"]})
                run("meson", "test", "-C", build_dir, "multi-instance-hardening", "--print-errorlogs",
                    env={**ENV, "VR_HARDENING_DEMO_POSTGRES": dsn["hardening_demo"],
                         "VR_HARDENING_ACCOUNTS_POSTGRES": dsn["hardening_accounts"]})
                run("meson", "test", "-C", build_dir, "load-benchmark", "--print-errorlogs",
                    env={**ENV, "VR_BENCH_DEMO_POSTGRES": dsn["bench_demo"],
                         "VR_BENCH_ACCOUNTS_POSTGRES": dsn["bench_accounts"]})
                if legacy_ok:
                    admin_migration(dsn["admin"])

        def site():
            run("npm", "ci", "--no-audit", "--no-fund", cwd=source / "site")
            run("npm", "run", "build", cwd=source / "site", env={**ENV, "WASI_SYSROOT": WASI})

        def legacy_build():
            legacy_dir.mkdir()
            build(snapshot(legacy_dir, LEGACY_REVISION), legacy_dir / "build")

        step("Application externe sans outillage WebAssembly", lambda: standalone(source, work))
        built = step("Compilation de la démo WebAssembly",
                     lambda: build(source, build_dir, "-Ddemo=enabled", "-Dtests=enabled"))
        step("Tests Meson, HTTP et SQLite",
             lambda: run("meson", "test", "-C", build_dir, "--print-errorlogs"), blocked=not built)
        legacy_ok = step("Compilation de la référence de migration 67852a1", legacy_build, blocked=not built)
        step("Migration et administration SQLite", admin_migration, blocked=not (built and legacy_ok))
        step("PostgreSQL : noyau et HTTP, migration si la référence est compilée",
             postgresql_tests, blocked=not built)
        step("Redis : cache et diffusion entre deux instances", lambda: redis(build_dir, work), blocked=not built)
        step("Chromium : rendu interactif, export et hors-ligne",
             lambda: browser(source, demo, work, install_deps=args.install_browser_deps), blocked=not built)
        step("Construction et vérification du site de documentation", site)
        compose_tests(source, work)

    with tempfile.TemporaryDirectory(prefix="vr-release-") as directory:
        work = Path(directory)
        if args.compose_only:
            sys.path.insert(0, str(ROOT / "tests"))
            compose_tests(ROOT, work)
        else:
            full_validation(work)

    print("\nRésultats :", flush=True)
    failed = False
    for status, name, detail in results:
        print(f"  {status:7} {name}" + (f" — {detail}" if detail else ""))
        allowed = args.allow_missing_compose and status == "IGNORÉ" and name.startswith("Compose / Nginx")
        failed |= status != "RÉUSSI" and not allowed
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
