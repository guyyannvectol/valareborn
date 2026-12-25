"""Exercise keyed dynamic lines and Server/WebAssembly parity on the demo server."""

import base64
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
from pathlib import Path

from admin import Admin, serve
from async_admin import receive_text, send_text, websocket


def check_keyed_lines(client, port):
    html = client.request("/lignes/")
    ticket = re.search(r'data-vr-ticket="([^"]+)"', html)[1]
    assert 'data-vr-key="carnets"' in html and 'data-vr-key="stylos"' in html
    assert "0 / 5 — En cours" in html
    parent = re.search(r'data-vr-component="(\d+)" data-vr-mode="server">', html)[1]
    carnets = re.search(r'data-vr-component="(\d+)" data-vr-mode="server" data-vr-key="carnets"', html)[1]
    stylos = re.search(r'data-vr-component="(\d+)" data-vr-mode="server" data-vr-key="stylos"', html)[1]

    with websocket(client, port, f"/_vr/socket?{ticket}") as (sock, stream):
        # Pack carnets twice and stylos once.
        for cid, expected, total in ((carnets, "1 / 3", 1), (carnets, "2 / 3", 2), (stylos, "1 / 2", 3)):
            send_text(sock, f"{cid}:1".encode())
            view = receive_text(stream).decode()
            assert view.startswith(cid + "\n") and f"<output>{expected}</output>" in view
            summary = receive_text(stream).decode()
            assert summary.startswith(parent + "\n") and f"{total} / 5 — En cours" in summary

        # Insert "classeurs" at head.
        send_text(sock, f"{parent}:1".encode())
        summary = receive_text(stream).decode()
        assert summary.startswith(parent + "\n") and "3 / 9 — En cours" in summary
        patch_raw = receive_text(stream).decode()
        assert patch_raw.startswith("children\n")
        patch = json.loads(patch_raw.split("\n", 1)[1])
        assert patch["parent"] == int(parent)
        assert patch["removed"] == []
        assert len(patch["added"]) == 1
        classeurs = str(patch["added"][0]["id"])
        assert 'data-vr-key="classeurs"' in patch["added"][0]["html"]
        assert patch["order"] == [int(classeurs), int(carnets), int(stylos)]

        # Reverse order: no additions, no removals, exact reversed IDs.
        send_text(sock, f"{parent}:2".encode())
        receive_text(stream)
        patch = json.loads(receive_text(stream).decode().split("\n", 1)[1])
        assert patch["added"] == [] and patch["removed"] == []
        assert patch["order"] == [int(stylos), int(carnets), int(classeurs)]

        # Update target parameter of "stylos" via Mount.keyed updater without remount.
        send_text(sock, f"{parent}:4".encode())
        summary = receive_text(stream).decode()
        assert "3 / 11 — En cours" in summary
        stylos_view = receive_text(stream).decode()
        assert stylos_view.startswith(stylos + "\n") and "<output>1 / 4</output>" in stylos_view

        # Remove first item ("stylos"): "carnets" keeps 2/3, "classeurs" keeps 0/4.
        send_text(sock, f"{parent}:3".encode())
        summary = receive_text(stream).decode()
        assert "2 / 7 — En cours" in summary
        patch = json.loads(receive_text(stream).decode().split("\n", 1)[1])
        assert patch["removed"] == [int(stylos)]
        assert patch["order"] == [int(carnets), int(classeurs)]

        # Newly inserted "classeurs" handles events and updates parent total.
        send_text(sock, f"{classeurs}:1".encode())
        view = receive_text(stream).decode()
        assert view.startswith(classeurs + "\n") and "<output>1 / 4</output>" in view
        summary = receive_text(stream).decode()
        assert "3 / 7 — En cours" in summary


def check_preparation_parity(client, port, node):
    html = client.request("/preparation-parite/")
    ticket = re.search(r'data-vr-ticket="([^"]+)"', html)[1]
    server_id = re.search(r'data-vr-component="(\d+)" data-vr-mode="server"', html)[1]
    wasm_match = re.search(
        r'data-vr-mode="wasm" data-vr-module="([^"]+)" data-vr-initial-text="([^"]+)"', html
    )
    assert wasm_match is not None, html
    module_url, initial_b64 = wasm_match.groups()
    assert 'data-vr-mode="auto" data-vr-module="' in html
    initial_state = base64.b64decode(initial_b64).decode("utf-8")

    # Fetch compiled WASM binary.
    with client.opener.open(client.origin + module_url) as response:
        assert response.status == 200
        assert response.headers["Content-Type"].startswith("application/wasm")
        wasm_bytes = response.read()

    # Collect HTML after each step on Server.
    steps = [2, 1, 1, 1, 1, 2]
    server_views = []
    with websocket(client, port, f"/_vr/socket?{ticket}") as (sock, stream):
        send_text(sock, f"{server_id}:0".encode())
        server_views.append(receive_text(stream).decode().split("\n", 1)[1])
        for event in steps:
            send_text(sock, f"{server_id}:{event}".encode())
            server_views.append(receive_text(stream).decode().split("\n", 1)[1])

    # Run identical steps inside WebAssembly and assert exact HTML parity!
    wasm_script = """
        const assert = require("node:assert/strict");
        const { initial, steps, expected } = JSON.parse(process.argv[1]);
        const module = new WebAssembly.Module(require("node:fs").readFileSync(0));
        assert.deepEqual(WebAssembly.Module.imports(module), []);
        const api = new WebAssembly.Instance(module).exports;
        function put(text) {
            const bytes = new TextEncoder().encode(text + String.fromCharCode(0));
            const pointer = api.malloc(bytes.length);
            new Uint8Array(api.memory.buffer).set(bytes, pointer);
            return pointer;
        }
        function read(pointer) {
            const bytes = new Uint8Array(api.memory.buffer);
            return new TextDecoder().decode(bytes.subarray(pointer, bytes.indexOf(0, pointer)));
        }
        let state = put(initial);
        assert.equal(api.vr_text_validate(state), 1);
        assert.equal(read(api.vr_text_view(state)), expected[0]);
        for (let i = 0; i < steps.length; i++) {
            state = api.vr_text_dispatch(state, steps[i], put(""));
            assert.notEqual(state, 0);
            assert.equal(read(api.vr_text_view(state)), expected[i + 1]);
        }
    """
    payload = json.dumps({"initial": initial_state, "steps": steps, "expected": server_views})
    subprocess.run([node, "-e", wasm_script, payload], input=wasm_bytes, check=True, timeout=10)


def main(demo, node):
    with tempfile.TemporaryDirectory(prefix="vr-keyed-lines-") as directory, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.close()
        env = {**os.environ, "PORT": str(port), "VR_SQLITE": str(Path(directory) / "demo.sqlite")}
        for variable in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
            env.pop(variable, None)
        client = Admin(port)
        with serve(demo, env, client):
            check_keyed_lines(client, port)
            check_preparation_parity(client, port, node)
    print("Lignes dynamiques à clés stables et parité Server/WebAssembly : OK")


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve(), sys.argv[2])
