#!/usr/bin/env python3
"""Measure ValaReborn build, startup, RSS, test suite and optional load benchmark.

Distinguishes native execution (x86_64 or arm64/aarch64) from QEMU user-mode
emulation and never reports emulated results as native ARM measurements.
"""

import argparse
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import platform
import shutil
import socket
import subprocess
import sys
import tempfile
import time


ROOT = Path(__file__).resolve().parents[1]


def cmd_output(*args):
    try:
        return subprocess.check_output(args, text=True, stderr=subprocess.DEVNULL).strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def detect_execution_mode():
    machine = platform.machine()
    # Check /proc/self/maps and /proc/cpuinfo for QEMU user-mode emulation markers.
    qemu_markers = False
    try:
        maps = Path("/proc/self/maps").read_text(encoding="utf-8", errors="ignore")
        if "qemu-" in maps:
            qemu_markers = True
    except OSError:
        pass
    try:
        cmdline = Path("/proc/1/cmdline").read_bytes()
        if b"qemu-" in cmdline:
            qemu_markers = True
    except OSError:
        pass
    if qemu_markers:
        return f"qemu-emulated-{machine}"
    if machine in ("aarch64", "arm64"):
        return "native-arm64"
    if machine in ("x86_64", "amd64"):
        return "native-x86_64"
    return f"native-{machine}"


def read_cpu_model():
    try:
        text = Path("/proc/cpuinfo").read_text(encoding="utf-8", errors="ignore")
        for prefix in ("model name", "Model", "Hardware", "CPU part"):
            for line in text.splitlines():
                if line.startswith(prefix) and ":" in line:
                    value = line.split(":", 1)[1].strip()
                    if value:
                        return value
    except OSError:
        pass
    return platform.processor() or platform.machine()


def read_mem_total_mib():
    try:
        for line in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            if line.startswith("MemTotal:"):
                kib = int(line.split()[1])
                return round(kib / 1024.0, 1)
    except (OSError, ValueError):
        pass
    return None


def read_proc_rss_kib(pid):
    rss = hwm = None
    try:
        for line in Path(f"/proc/{pid}/status").read_text(encoding="utf-8").splitlines():
            if line.startswith("VmRSS:"):
                rss = int(line.split()[1])
            elif line.startswith("VmHWM:"):
                hwm = int(line.split()[1])
    except (OSError, ValueError):
        pass
    return rss, hwm


def read_os_release():
    try:
        data = dict(
            line.split("=", 1)
            for line in Path("/etc/os-release").read_text(encoding="utf-8").splitlines()
            if "=" in line
        )
        return data.get("PRETTY_NAME", "").strip('"')
    except OSError:
        return platform.platform()


def free_port():
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        return listener.getsockname()[1]


def has_wasm_toolchain(wasi_sysroot):
    clang = shutil.which("clang")
    wasm_ld = any(shutil.which(name) for name in ("wasm-ld", "wasm-ld-19", "wasm-ld-18", "wasm-ld-17"))
    libc = (Path(wasi_sysroot) / "lib" / "wasm32-wasi" / "libc.a").is_file()
    return bool(clang and wasm_ld and libc)


def build_env():
    env = dict(os.environ)
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env.setdefault("CCACHE_DISABLE", "1")
    return env


def run_timed(args, *, env, cwd=None, quiet=False):
    t0 = time.perf_counter()
    stdout = sys.stderr if quiet else None
    proc = subprocess.run(args, env=env, cwd=cwd, stdout=stdout, check=True)
    return round(time.perf_counter() - t0, 3), proc


def measure_server_startup_and_rss(binary, args, work, *, env, path="/"):
    port = free_port()
    srv_env = {**env, "PORT": str(port), "VR_SQLITE": str(work / "measure.sqlite")}
    for var in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST", "VR_DATABASE_URL"):
        srv_env.pop(var, None)

    t0 = time.perf_counter()
    proc = subprocess.Popen(
        [str(binary), *args],
        cwd=work,
        env=srv_env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
    )
    try:
        deadline = t0 + 15.0
        first_status = None
        while True:
            if proc.poll() is not None:
                err = proc.stderr.read() if proc.stderr else ""
                raise RuntimeError(f"Le serveur s’est arrêté prématurément ({proc.returncode}): {err}")
            try:
                conn = HTTPConnection("127.0.0.1", port, timeout=1.0)
                try:
                    conn.request("GET", path)
                    resp = conn.getresponse()
                    resp.read()
                    first_status = resp.status
                    break
                finally:
                    conn.close()
            except OSError:
                if time.perf_counter() >= deadline:
                    raise TimeoutError("Le serveur n’a pas répondu dans le délai imparti")
                time.sleep(0.01)
        startup_ms = round((time.perf_counter() - t0) * 1000.0, 2)
        rss_idle_kib, hwm_idle_kib = read_proc_rss_kib(proc.pid)

        # Warm 20 sequential requests and re-measure RSS.
        for _ in range(20):
            conn = HTTPConnection("127.0.0.1", port, timeout=2.0)
            try:
                conn.request("GET", path)
                resp = conn.getresponse()
                resp.read()
                assert resp.status == first_status
            finally:
                conn.close()
        rss_warm_kib, hwm_warm_kib = read_proc_rss_kib(proc.pid)
        return {
            "path": path,
            "http_status": first_status,
            "startup_ms": startup_ms,
            "rss_after_start_kib": rss_idle_kib,
            "rss_after_20_req_kib": rss_warm_kib,
            "rss_hwm_kib": hwm_warm_kib or hwm_idle_kib,
        }
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", "-j", type=int, default=0,
                        help="Nombre de tâches Ninja (0 = défaut Meson/Ninja, 1 = mono-thread matériel modeste)")
    parser.add_argument("--buildtype", default="debugoptimized",
                        choices=("plain", "debug", "debugoptimized", "release"),
                        help="Type de build Meson pour la mesure (défaut: debugoptimized)")
    parser.add_argument("--ssr-only", action="store_true",
                        help="Ne compiler que la bibliothèque SSR (sans démo WebAssembly ni tests)")
    parser.add_argument("--benchmark", choices=("none", "smoke", "full"), default="smoke",
                        help="Niveau du banc de charge mixte tests/load_benchmark.py (défaut: smoke)")
    parser.add_argument("--build-deb", action="store_true",
                        help="Construire aussi le paquet .deb natif dans un dossier temporaire")
    parser.add_argument("--wasi-sysroot", default=os.environ.get("WASI_SYSROOT", "/usr"))
    parser.add_argument("--json", action="store_true", help="Afficher uniquement le JSON structuré")
    args = parser.parse_args()

    env = build_env()
    compile_jobs = ["-j", str(args.jobs)] if args.jobs > 0 else []
    wasm_available = has_wasm_toolchain(args.wasi_sysroot)

    report = {
        "platform": {
            "execution_mode": detect_execution_mode(),
            "machine": platform.machine(),
            "dpkg_arch": cmd_output("dpkg", "--print-architecture"),
            "os": read_os_release(),
            "cpu_model": read_cpu_model(),
            "cpu_count": os.cpu_count(),
            "mem_total_mib": read_mem_total_mib(),
            "buildtype": args.buildtype,
            "ninja_jobs": args.jobs if args.jobs > 0 else "auto",
            "wasm_toolchain": wasm_available,
            "versions": {
                "valac": cmd_output("valac", "--version"),
                "meson": cmd_output("meson", "--version"),
                "ninja": cmd_output("ninja", "--version"),
                "gcc": cmd_output("gcc", "--version").splitlines()[0] if shutil.which("gcc") else "",
            },
        },
        "measurements": {},
    }

    with tempfile.TemporaryDirectory(prefix="vr-measure-") as tmp:
        work = Path(tmp)

        # 1. Clean SSR-only build (no Wasm toolchain needed).
        ssr_dir = work / "build-ssr"
        setup_s, _ = run_timed(
            ["meson", "setup", str(ssr_dir), str(ROOT), "--wrap-mode=nodownload",
             f"--buildtype={args.buildtype}", "-Ddemo=disabled", "-Dtests=disabled"],
            env=env, quiet=args.json,
        )
        compile_s, _ = run_timed(
            ["meson", "compile", "-C", str(ssr_dir), *compile_jobs],
            env=env, quiet=args.json,
        )
        report["measurements"]["ssr_library_build"] = {
            "setup_s": setup_s,
            "compile_s": compile_s,
            "total_s": round(setup_s + compile_s, 3),
        }

        if args.build_deb:
            deb_out = work / "deb"
            deb_env = {**env}
            if args.jobs > 0:
                deb_env["VR_BUILD_JOBS"] = str(args.jobs)
            deb_s, _ = run_timed(["bash", str(ROOT / "tools/package-deb.sh"), str(deb_out)],
                                 env=deb_env, quiet=args.json)
            deb_files = sorted(p.name for p in deb_out.glob("*.deb"))
            report["measurements"]["debian_package"] = {
                "build_s": deb_s,
                "packages": deb_files,
            }

        if not args.ssr_only:
            full_dir = work / "build-full"
            demo_opt = "enabled" if wasm_available else "disabled"
            full_setup_s, _ = run_timed(
                ["meson", "setup", str(full_dir), str(ROOT), "--wrap-mode=nodownload",
                 f"--buildtype={args.buildtype}", f"-Ddemo={demo_opt}", "-Dtests=enabled",
                 f"-Dwasi_sysroot={args.wasi_sysroot}"],
                env=env, quiet=args.json,
            )
            full_compile_s, _ = run_timed(
                ["meson", "compile", "-C", str(full_dir), *compile_jobs],
                env=env, quiet=args.json,
            )
            report["measurements"]["full_build"] = {
                "demo_enabled": wasm_available,
                "setup_s": full_setup_s,
                "compile_s": full_compile_s,
                "total_s": round(full_setup_s + full_compile_s, 3),
            }

            # 2. Startup + RSS measurement on valareborn-demo (or valareborn-accounts if no demo).
            if wasm_available:
                report["measurements"]["demo_runtime"] = measure_server_startup_and_rss(
                    full_dir / "valareborn-demo", ["serve"], work / "run-demo" if False else work,
                    env=env, path="/a-propos/",
                )
            else:
                report["measurements"]["accounts_runtime"] = measure_server_startup_and_rss(
                    full_dir / "valareborn-accounts", [], work,
                    env=env, path="/",
                )

            # 3. Meson test suite timing.
            test_args = ["meson", "test", "-C", str(full_dir), "--print-errorlogs"]
            if args.jobs > 0:
                test_args.extend(["--num-processes", str(args.jobs)])
            test_s, _ = run_timed(test_args, env=env, quiet=args.json)
            report["measurements"]["meson_test"] = {
                "duration_s": test_s,
                "status": "passed",
            }

            # 4. Mixed application load benchmark (when demo is built).
            if wasm_available and args.benchmark != "none":
                bench_cmd = [
                    sys.executable, str(ROOT / "tests/load_benchmark.py"),
                    str(full_dir / "valareborn-demo"),
                    str(full_dir / "valareborn-accounts"),
                    "--json",
                ]
                if args.benchmark == "smoke":
                    bench_cmd.append("--smoke")
                t0 = time.perf_counter()
                bench_out = subprocess.check_output(bench_cmd, env=env, text=True)
                bench_s = round(time.perf_counter() - t0, 3)
                report["measurements"]["load_benchmark"] = {
                    "mode": args.benchmark,
                    "duration_s": bench_s,
                    "results": json.loads(bench_out),
                }

    if args.json:
        print(json.dumps(report, indent=2, ensure_ascii=False))
        return 0

    p = report["platform"]
    m = report["measurements"]
    print(f"# Mesures ValaReborn — {p['execution_mode']} ({p['machine']}, dpkg: {p['dpkg_arch']})")
    print(f"- Système : {p['os']}")
    print(f"- CPU : {p['cpu_model']} ({p['cpu_count']} cœurs) · RAM : {p['mem_total_mib']} MiB")
    print(f"- Chaîne : {p['versions']['valac']} · Meson {p['versions']['meson']} · Ninja {p['versions']['ninja']} · {p['versions']['gcc']}")
    print(f"- Configuration : buildtype={p['buildtype']}, jobs={p['ninja_jobs']}, Wasm={p['wasm_toolchain']}")
    print()
    ssr = m["ssr_library_build"]
    print(f"- Build bibliothèque SSR seule : {ssr['total_s']} s (setup {ssr['setup_s']} s + compile {ssr['compile_s']} s)")
    if "debian_package" in m:
        deb = m["debian_package"]
        print(f"- Paquet Debian : {deb['build_s']} s ({', '.join(deb['packages'])})")
    if "full_build" in m:
        fb = m["full_build"]
        print(f"- Build complet (demo={fb['demo_enabled']}) : {fb['total_s']} s (setup {fb['setup_s']} s + compile {fb['compile_s']} s)")
    rt = m.get("demo_runtime") or m.get("accounts_runtime")
    if rt:
        rss_mb = round(rt["rss_after_20_req_kib"] / 1024.0, 2) if rt["rss_after_20_req_kib"] else None
        hwm_mb = round(rt["rss_hwm_kib"] / 1024.0, 2) if rt["rss_hwm_kib"] else None
        print(f"- Démarrage HTTP ({rt['path']} → {rt['http_status']}) : {rt['startup_ms']} ms")
        print(f"- Mémoire RSS : {rss_mb} MiB après 20 requêtes (pic HWM : {hwm_mb} MiB)")
    if "meson_test" in m:
        print(f"- Suite `meson test` : {m['meson_test']['duration_s']} s ({m['meson_test']['status']})")
    if "load_benchmark" in m:
        lb = m["load_benchmark"]
        http = lb["results"]["http"]
        print(f"- Banc de charge ({lb['mode']}, {lb['duration_s']} s) : HTTP {http['throughput_rps']} req/s (p50 {http['p50_ms']} ms, p95 {http['p95_ms']} ms)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
