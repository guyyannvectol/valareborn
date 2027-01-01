"""Analyze an unsaved page using the compiler shipped alongside this bridge."""

import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from pages import CODE_MARKER, DIRECTIVES, INTERPOLATION, LOOP_LINE, MODES, PRERENDER_VALUES, PageError, generate_page


def utf16(text):
    return len(text.encode("utf-16-le")) // 2


def utf16_offsets(text, offsets):
    result = {}
    previous = total = 0
    for offset in sorted(set(offsets)):
        total += utf16(text[previous:offset])
        result[offset] = total
        previous = offset
    return result


def diagnostic(source, start, end, message, origin="ValaReborn", severity="error"):
    return {
        "start": utf16(source[:start]),
        "end": utf16(source[:end]),
        "message": message,
        "source": origin,
        "severity": severity,
    }


def vala_options():
    try:
        result = subprocess.run(
            ["pkg-config", "--variable=vapidir", "valareborn"],
            capture_output=True, text=True, timeout=3, check=True,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    directory = result.stdout.strip()
    if not directory or not (Path(directory) / "valareborn.vapi").is_file():
        return []
    return ["--vapidir=" + directory, "--pkg=valareborn"]


def project_sources(root, active, requested):
    if not root or not active:
        return []
    root = Path(root).resolve()
    active = Path(active).resolve()
    sources = {}
    for relative in requested:
        path = (root / relative).resolve()
        if path != active and path.is_relative_to(root) and path.suffix in (".vala", ".vr") and path.is_file():
            sources[path] = None
    return list(sources)


def vala_diagnostics(source, generated, mappings, options, sources=()):
    line_offsets = [0] + [match.end() for match in re.finditer("\n", generated)]
    with tempfile.TemporaryDirectory(prefix="valareborn-editor-") as directory:
        path = Path(directory) / "page.vala"
        path.write_text(generated, encoding="utf-8")
        inputs = [str(path)]
        for index, dependency in enumerate(sources):
            if dependency.suffix == ".vr":
                try:
                    companion, _ = generate_page(dependency.read_text(encoding="utf-8"), "companion.vr")
                except (OSError, UnicodeError, PageError):
                    continue
                dependency = Path(directory) / f"companion-{index}.vala"
                dependency.write_text(companion, encoding="utf-8")
            inputs.append(str(dependency))
        try:
            result = subprocess.run(
                ["valac", "--ccode", "--library=vr_editor", "--no-color",
                 "-D", "VR_TEST_BUILD",
                 "--directory=" + directory, *options, *inputs],
                capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=5,
            )
        except (OSError, subprocess.SubprocessError):
            return []

    pattern = re.compile(
        re.escape(str(path)) + r":(\d+)\.(\d+)(?:-(\d+)\.(\d+))?: (error|warning): (.*)"
    )
    diagnostics = []
    for line in result.stderr.splitlines():
        match = pattern.fullmatch(line)
        if not match:
            continue
        row, col, end_row, end_col, severity, message = match.groups()
        start = line_offsets[int(row) - 1] + int(col) - 1
        # valac reports Unicode character columns and an inclusive end.
        end = line_offsets[int(end_row or row) - 1] + int(end_col or col)
        for original, projected, length in mappings:
            if start <= projected + length and end > projected:
                diagnostics.append(diagnostic(
                    source, original + max(start - projected, 0),
                    original + min(end - projected, length), message, "valac", severity,
                ))
                break
    return diagnostics


def page_diagnostics(source, options, sources=()):
    try:
        generated, mappings = generate_page(source, "page.vr")
    except PageError as error:
        return [diagnostic(source, error.start, error.end, str(error))]
    return vala_diagnostics(source, generated, mappings, options, sources) if options and mappings else []


def project(source, options, sources=()):
    generated, mappings = generate_page(source, "page.vr", for_completion=True)
    original_offsets = utf16_offsets(source, (o + delta for o, _, n in mappings for delta in (0, n)))
    projected_offsets = utf16_offsets(generated, (p + delta for _, p, n in mappings for delta in (0, n)))
    companion_sources = []
    for dependency in sources:
        if dependency.suffix == ".vala" and dependency.is_file():
            companion_sources.append({"kind": "vala", "path": str(dependency)})
        elif dependency.suffix == ".vr" and dependency.is_file():
            try:
                companion, _ = generate_page(
                    dependency.read_text(encoding="utf-8"), str(dependency), for_completion=True,
                )
            except (OSError, UnicodeError, PageError):
                continue
            companion_sources.append({"kind": "vr", "generated": companion})
    vala_opts = ["-D", "VR_TEST_BUILD", *options] if options else []
    return {
        "generated": generated,
        "mappings": [
            [original_offsets[o], projected_offsets[p], original_offsets[o + n] - original_offsets[o]]
            for o, p, n in mappings
        ],
        "valaOptions": vala_opts,
        "companionSources": companion_sources,
    }


def analyze(source, options, sources=()):
    return {"diagnostics": page_diagnostics(source, options, sources), **project(source, options, sources)}


if __name__ == "__main__":
    if sys.argv[1:] == ["--metadata"]:
        result = {
            "directives": DIRECTIVES, "modes": list(MODES), "prerender": PRERENDER_VALUES,
            "codeMarker": CODE_MARKER, "interpolation": INTERPOLATION, "loopLine": LOOP_LINE,
        }
    else:
        request = json.load(sys.stdin)
        if isinstance(request, str):
            request = {"source": request}
        source = request["source"]
        options = vala_options()
        if options:
            packages = dict.fromkeys(request.get("packages", []))
            options.extend("--pkg=" + name for name in packages if name != "valareborn"
                           and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.+-]*", name))
        sources = project_sources(request.get("root"), request.get("active"), request.get("sources", []))
        if sys.argv[1:] == ["--diagnostics"]:
            result = page_diagnostics(source, options, sources)
        else:
            result = project(source, options, sources)
    print(json.dumps(result))
