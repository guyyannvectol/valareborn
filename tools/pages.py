"""Compile declarative HTML and Vala into a normal Vala component."""

import json
from pathlib import Path
import re
import sys


MODES = {
    "Static": "STATIC",
    "InteractiveServer": "INTERACTIVE_SERVER",
    "InteractiveWebAssembly": "INTERACTIVE_WEBASSEMBLY",
    "InteractiveAuto": "INTERACTIVE_AUTO",
}


def split_page(path):
    directives = {}
    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    for index, line in enumerate(lines):
        if not line.startswith("@"):
            break
        match = re.fullmatch(r"@(component|page|title|rendermode|prerender) +(.+)", line.rstrip("\r\n"))
        if not match or match[1] in directives:
            raise ValueError(f"{path}:{index + 1} : directive de page inconnue ou dupliquée")
        directives[match[1]] = match[2].strip()
    else:
        index = len(lines)
    markup = "".join(lines[index:])
    code = ""
    marker = re.search(r"^@code[ \t]*\{[ \t]*\n", markup, re.M)
    if marker:
        markup, code = markup[:marker.start()], markup[marker.end():].rstrip()
        if not code.endswith("\n}") and code != "}":
            raise ValueError(f"{path} : le bloc @code doit se terminer par }} sur sa propre ligne")
        code = code[:-1]
    return directives, markup.strip(), code


def vala_string(value):
    return json.dumps(value, ensure_ascii=False)


def compile_page(path, output):
    directives, markup, code = split_page(path)
    name = directives.get("component", "")
    if not re.fullmatch(r"[A-Z][A-Za-z0-9_]*", name):
        raise ValueError(f"{path} : @component doit déclarer un nom de classe Vala")
    try:
        route = json.loads(directives["page"]) if "page" in directives else None
        title = json.loads(directives.get("title", vala_string(name)))
        if ("page" in directives and (not isinstance(route, str) or not route.startswith("/")) or
                not isinstance(title, str)):
            raise ValueError()
    except ValueError:
        raise ValueError(f'{path} : utilisez @page "/chemin/" et, facultativement, @title "Titre"') from None
    requested_mode = directives.get("rendermode")
    if requested_mode is not None and requested_mode not in MODES:
        raise ValueError(f"{path} : mode de rendu inconnu : {requested_mode}")
    mode = "null" if requested_mode is None else "ValaReborn.RenderMode." + MODES[requested_mode]
    prerender = directives.get("prerender", "null")
    if "prerender" in directives and prerender not in {"true", "false"}:
        raise ValueError(f"{path} : @prerender accepte true ou false")
    if route is None and directives.keys() - {"component"}:
        raise ValueError(f"{path} : @title, @rendermode et @prerender configurent une route @page")

    fragments = []
    for index, part in enumerate(re.split(r"\{\{(.*?)\}\}", markup, flags=re.S)):
        if index % 2:
            if not part.strip():
                raise ValueError(f"{path} : expression {{{{ … }}}} vide")
            fragments.append(f"GLib.Markup.escape_text (({part.strip()}))")
        elif part:
            if "{{" in part:
                raise ValueError(f"{path} : expression {{{{ … }}}} non fermée")
            fragments.append(vala_string(part))
    html = " +\n            ".join(fragments) or '""'
    register = "" if route is None else f"""
    public static void register (ValaReborn.Application app) throws ValaReborn.RouteError {{
        app.add_page_route ({vala_string(route)}, {vala_string(title)},
            request => new ValaReborn.Mount (new {name} (), null, {prerender}), {mode});
    }}
"""
    output.write_text(f"""// Generated from {path.name}.
internal class {name} : ValaReborn.Component {{
    public override string render () {{
        return {html};
    }}
{register}{code}}}
""", encoding="utf-8")


if __name__ == "__main__":
    try:
        compile_page(Path(sys.argv[1]), Path(sys.argv[2]))
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from None
