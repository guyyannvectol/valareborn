#!/usr/bin/env bash
# Script de démonstration reproductible du parcours ValaReborn + Vim/Neovim.
# Fonctionne soit avec le paquet Debian installé (valareborn dans le PATH),
# soit directement depuis un checkout du dépôt ValaReborn.
set -euo pipefail

STEP_DELAY="${VR_DEMO_DELAY:-0}"
pause() {
    if [[ "$STEP_DELAY" != "0" ]]; then
        sleep "$STEP_DELAY"
    fi
}

banner() {
    printf '\n\033[1;34m==> %s\033[0m\n' "$1"
    pause
}

SCRIPT_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
if [[ -x "$SCRIPT_DIR/../../../tools/valareborn" ]]; then
    REPO_ROOT=$(cd -- "$SCRIPT_DIR/../../.." && pwd)
    VR_CLI="$REPO_ROOT/tools/valareborn"
elif command -v valareborn >/dev/null 2>&1; then
    VR_CLI="valareborn"
    REPO_ROOT=""
else
    echo "valareborn introuvable (installez le paquet Debian ou exécutez depuis le dépôt source)." >&2
    exit 1
fi

VIM_PATH=$("$VR_CLI" vim-path)
if [[ -n "$REPO_ROOT" ]]; then
    PAGES_PY="$REPO_ROOT/tools/pages.py"
    VR_LSP="$REPO_ROOT/tools/vr-lsp.py"
else
    PAGES_PY="/usr/share/valareborn/pages.py"
    VR_LSP="/usr/share/valareborn/vr-lsp.py"
fi

WORK=$(mktemp -d -t valareborn-vim-demo-XXXXXX)
trap 'rm -rf -- "$WORK"' EXIT

banner "1. Informations d’installation et chemin du plugin Vim/Neovim"
"$VR_CLI" --version
printf 'Plugin Vim/Neovim : %s\n' "$VIM_PATH"
printf 'Serveur LSP .vr   : %s\n' "$VR_LSP"

banner "2. Création d’une application SSR et test en pur Vala (valareborn test -j 1)"
APP="$WORK/mon-app"
"$VR_CLI" new "$APP"
if [[ -n "$REPO_ROOT" ]]; then
    mkdir -p "$APP/subprojects/valareborn/web" "$APP/subprojects/valareborn/tools"
    for f in VERSION meson.build meson_options.txt web/runtime.xml web/runtime.js web/style.css tools/pages.py; do
        cp "$REPO_ROOT/$f" "$APP/subprojects/valareborn/$f"
    done
    cp -r "$REPO_ROOT/src" "$APP/subprojects/valareborn/src"
fi
(cd "$APP" && "$VR_CLI" test app -j 1)

banner "3. Vérification quickfix d’une page .vr valide puis invalide (pages.py --check)"
python3 -B "$PAGES_PY" --check "$APP/pages/counter.vr"
echo "OK : pages/counter.vr valide"
BROKEN="$WORK/broken.vr"
printf '@component Broken\n@page "/"\n@rendermode Invalide\n\n<p>Test</p>\n' > "$BROKEN"
if python3 -B "$PAGES_PY" --check "$BROKEN"; then
    echo "ERREUR : la page cassée aurait dû échouer" >&2
    exit 1
else
    echo "(Diagnostic quickfix attendu ci-dessus)"
fi

banner "4. Démonstration du serveur LSP léger .vr (complétion directives, HTML et @bind)"
python3 -B - "$VR_LSP" "$APP" <<'PY'
import json, os, subprocess, sys
from pathlib import Path

vr_lsp, app_dir = Path(sys.argv[1]), Path(sys.argv[2])
proc = subprocess.Popen(
    [sys.executable, "-B", str(vr_lsp), "--no-vls", "--no-valac"],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
)
def send(msg):
    raw = json.dumps(msg).encode("utf-8")
    proc.stdin.write(f"Content-Length: {len(raw)}\r\n\r\n".encode("ascii") + raw)
    proc.stdin.flush()
def recv():
    headers = {}
    while True:
        line = proc.stdout.readline()
        if line in (b"\r\n", b"\n"):
            break
        k, v = line.decode("ascii").split(":", 1)
        headers[k.strip().lower()] = v.strip()
    return json.loads(proc.stdout.read(int(headers["content-length"])).decode("utf-8"))
def req(rid, method, params):
    send({"jsonrpc": "2.0", "id": rid, "method": method, "params": params})
    while True:
        m = recv()
        if m.get("id") == rid:
            return m["result"]

req(1, "initialize", {"processId": os.getpid(), "rootUri": app_dir.as_uri(), "capabilities": {}})
send({"jsonrpc": "2.0", "method": "initialized", "params": {}})
uri = (app_dir / "pages" / "demo.vr").as_uri()
send({"jsonrpc": "2.0", "method": "textDocument/didOpen", "params": {
    "textDocument": {"uri": uri, "languageId": "vr", "version": 1,
                     "text": '@component Demo\n@page "/"\n@rendermode \n<input @bi>\n'}
}})
recv()  # publishDiagnostics
modes = [i["label"] for i in req(2, "textDocument/completion", {
    "textDocument": {"uri": uri}, "position": {"line": 2, "character": 12}
})["items"]]
binds = [i["label"] for i in req(3, "textDocument/completion", {
    "textDocument": {"uri": uri}, "position": {"line": 3, "character": 10}
})["items"]]
print("Complétion @rendermode :", ", ".join(modes))
print("Complétion <input @bi  :", ", ".join(binds))
req(4, "shutdown", {})
send({"jsonrpc": "2.0", "method": "exit", "params": {}})
proc.wait(timeout=5)
PY

banner "Démonstration terminée avec succès !"
