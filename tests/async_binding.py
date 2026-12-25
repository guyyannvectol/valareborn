"""Exercise async component mount, two-way @bind with validation, and @if/@foreach in .vr."""

import os
import re
import socket
import sys
import tempfile
from pathlib import Path

from admin import Admin, serve
from async_admin import receive_text, send_text, websocket


def check_interactive_form(client, port):
    html = client.request("/formulaire-interactif/")
    ticket = re.search(r'data-vr-ticket="([^"]+)"', html)[1]
    comp_id = re.search(r'data-vr-component="(\d+)" data-vr-mode="server"', html)[1]
    assert 'data-vr-loading="1"' in html, html
    assert "Chargement des préférences…" in html

    with websocket(client, port, f"/_vr/socket?{ticket}") as (sock, stream):
        # 1. on_mount_async completes and pushes the loaded form frame automatically.
        loaded = receive_text(stream).decode()
        assert loaded.startswith(comp_id + "\n"), loaded
        body = loaded.split("\n", 1)[1]
        assert 'data-vr-loading="1"' not in body
        assert 'data-vr-value="express"' in body
        assert 'name="title"' in body

        form_event = re.search(r'<form[^>]*data-vr-event="(\d+)"', body)[1]
        title_event = re.search(r'<input[^>]*name="title"[^>]*data-vr-event="(\d+)"', body)[1]
        quantity_event = re.search(r'<input[^>]*name="quantity"[^>]*data-vr-event="(\d+)"', body)[1]
        priority_event = re.search(r'<select[^>]*name="priority"[^>]*data-vr-event="(\d+)"', body)[1]
        urgent_event = re.search(r'<input[^>]*name="urgent"[^>]*data-vr-event="(\d+)"', body)[1]
        note_event = re.search(r'<textarea[^>]*name="note"[^>]*data-vr-event="(\d+)"', body)[1]

        assert f'data-vr-event="{title_event}" data-vr-bind="input"' in body
        assert f'data-vr-event="{quantity_event}" data-vr-bind="change"' in body
        assert f'data-vr-event="{priority_event}" data-vr-bind="change"' in body
        assert f'data-vr-event="{urgent_event}" data-vr-bind="change"' in body
        assert f'data-vr-event="{note_event}" data-vr-bind="change"' in body

        # 2. Live validation via @bind:input + @bind:after.
        send_text(sock, f"{comp_id}:{title_event}:".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert 'data-vr-error="title"' in view and "Champ obligatoire : Titre" in view

        send_text(sock, f"{comp_id}:{title_event}:   ".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert 'data-vr-error="title"' in view and "Valeur invalide pour Titre" in view

        send_text(sock, f"{comp_id}:{title_event}:Commande <b>Nord</b>".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert 'data-vr-error="title"' not in view
        assert 'value="Commande &lt;b&gt;Nord&lt;/b&gt;"' in view

        # 3. Quantity validation (non-positive rejected, then valid).
        send_text(sock, f"{comp_id}:{quantity_event}:0".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert 'data-vr-error="quantity"' in view and "positive" in view

        send_text(sock, f"{comp_id}:{quantity_event}:4".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert 'data-vr-error="quantity"' not in view

        # 4. Select, checkbox and textarea two-way bindings.
        send_text(sock, f"{comp_id}:{priority_event}:standard".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert 'data-vr-value="standard"' in view

        send_text(sock, f"{comp_id}:{urgent_event}:1".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert " checked>" in view or " checked " in view

        send_text(sock, f"{comp_id}:{note_event}:Livrer <matin>".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert ">Livrer &lt;matin&gt;</textarea>" in view

        # 5. Submit form without vr-payload -> summary + @foreach history.
        send_text(sock, f"{comp_id}:{form_event}".encode())
        view = receive_text(stream).decode().split("\n", 1)[1]
        assert 'data-vr-summary="1"' in view
        assert "Enregistré : Commande &lt;b&gt;Nord&lt;/b&gt; (4, standard, suivi)" in view
        assert "<li>Commande &lt;b&gt;Nord&lt;/b&gt; (4, standard, suivi)</li>" in view


def main(demo):
    with tempfile.TemporaryDirectory(prefix="vr-async-binding-") as directory, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        listener.close()
        env = {**os.environ, "PORT": str(port), "VR_SQLITE": str(Path(directory) / "demo.sqlite")}
        for variable in ("VR_ORIGIN", "VR_BIND_ALL", "VR_REDIS_HOST"):
            env.pop(variable, None)
        client = Admin(port)
        with serve(demo, env, client):
            check_interactive_form(client, port)
    print("Initialisation asynchrone, liaison bidirectionnelle @bind et validation : OK")


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
