"""Verify completion and diagnostics using the code shipped in the VSIX."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
from zipfile import ZipFile


def call_bridge(bridge, source, mode):
    output = subprocess.check_output(
        [sys.executable, "-B", str(bridge), mode],
        input=json.dumps(source), encoding="utf-8",
    )
    return json.loads(output)


with tempfile.TemporaryDirectory(prefix="valareborn-vsix-") as directory:
    with ZipFile(sys.argv[1]) as archive:
        extension = Path(__file__).resolve().parents[1]
        assert archive.read("extension/LICENSE.txt") == (extension.parent.parent / "LICENSE").read_bytes()
        assert archive.read("extension/THIRD_PARTY_NOTICES.md") == (
            extension / "THIRD_PARTY_NOTICES.md"
        ).read_bytes()
        for name in ("page_bridge.py", "pages.py"):
            archive.extract(f"extension/dist/{name}", directory)
    bridge = Path(directory) / "extension/dist/page_bridge.py"
    source = (
        "@component CounterPage\n\n"
        "<output>{{ count.ab</output>\n\n"
        "@code {\n    private int count;\n"
    )
    result = call_bridge(bridge, source, "--completion")
    assert "generated" in result and "mappings" in result, result
    generated = result["generated"]
    for text in ("count.ab", "private int count;"):
        start = source.index(text)
        assert any(
            original <= start and start + len(text) <= original + length
            and generated[projected + start - original:projected + start - original + len(text)] == text
            for original, projected, length in result["mappings"]
        ), (text, result)
    diagnostics = call_bridge(bridge, source, "--diagnostics")
    assert isinstance(diagnostics, list) and diagnostics, diagnostics
    assert "@code" in diagnostics[0]["message"], diagnostics
    diagnostics = call_bridge(bridge, source + "}\n", "--diagnostics")
    assert diagnostics and "non fermée" in diagnostics[0]["message"], diagnostics

print("VSIX : projection disponible pendant la saisie, diagnostics stricts.")
