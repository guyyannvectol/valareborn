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
DIRECTIVES = ("component", "page", "title", "rendermode", "prerender")
PRERENDER_VALUES = ("true", "false")
DIRECTIVE = re.compile(r"@(" + "|".join(DIRECTIVES) + r") +(.+)")


class PageError(ValueError):
    def __init__(self, message, start, end):
        super().__init__(message)
        self.start = start
        self.end = end


def split_page(source):
    directives = {}
    values = {}
    offset = 0
    for line in source.splitlines(keepends=True):
        if not line.startswith("@"):
            break
        directive = line.rstrip("\r\n")
        match = DIRECTIVE.fullmatch(directive)
        if not match or match[1] in directives:
            raise PageError("directive de page inconnue ou dupliquée", offset, offset + len(directive))
        value = match[2].strip()
        start = offset + match.start(2) + len(match[2]) - len(match[2].lstrip())
        directives[match[1]] = value
        values[match[1]] = (start, start + len(value))
        offset += len(line)
    markup = source[offset:]
    code_start = len(source)
    code = ""
    marker = re.search(r"^@code[ \t]*\{[ \t]*\n", markup, re.M)
    if marker:
        code_start = offset + marker.end()
        markup, code = markup[:marker.start()], markup[marker.end():].rstrip()
        if not code.endswith("\n}") and code != "}":
            start = offset + marker.start()
            raise PageError("le bloc @code doit se terminer par } sur sa propre ligne", start, start + 5)
        code = code[:-1]
    markup_start = offset + len(markup) - len(markup.lstrip())
    return directives, values, markup.strip(), markup_start, code, code_start


def vala_string(value):
    return json.dumps(value, ensure_ascii=False)


def generate_page(source, filename):
    directives, values, markup, markup_start, code, code_start = split_page(source)
    name = directives.get("component", "")
    if not re.fullmatch(r"[A-Z][A-Za-z0-9_]*", name):
        raise PageError("@component doit déclarer un nom de classe Vala", *values.get("component", (0, 0)))
    route = None
    title = name
    for key in ("page", "title"):
        if key not in directives:
            continue
        try:
            value = json.loads(directives[key])
            if not isinstance(value, str) or (key == "page" and not value.startswith("/")):
                raise ValueError()
        except ValueError:
            raise PageError('utilisez @page "/chemin/" et, facultativement, @title "Titre"', *values[key]) from None
        if key == "page":
            route = value
        else:
            title = value
    requested_mode = directives.get("rendermode")
    if requested_mode is not None and requested_mode not in MODES:
        raise PageError(f"mode de rendu inconnu : {requested_mode}", *values["rendermode"])
    mode = "null" if requested_mode is None else "ValaReborn.RenderMode." + MODES[requested_mode]
    prerender = directives.get("prerender", "null")
    if "prerender" in directives and prerender not in PRERENDER_VALUES:
        raise PageError("@prerender accepte true ou false", *values["prerender"])
    if route is None:
        route_setting = next((key for key in directives if key != "component"), None)
        if route_setting:
            raise PageError("@title, @rendermode et @prerender configurent une route @page", *values[route_setting])

    prefix = f"""// Generated from {filename}.
internal class {name} : ValaReborn.Component {{
    public override string render () {{
        return """
    fragments = [prefix]
    length = len(prefix)
    mappings = []
    offset = markup_start
    separator = ""
    for index, part in enumerate(re.split(r"\{\{(.*?)\}\}", markup, flags=re.S)):
        if index % 2:
            expression = part.strip()
            if not expression:
                raise PageError("expression {{ … }} vide", offset, offset + len(part) + 4)
            expression_start = offset + 2 + len(part) - len(part.lstrip())
            wrapper = "GLib.Markup.escape_text (("
            mappings.append((expression_start, length + len(separator) + len(wrapper), len(expression)))
            fragment = wrapper + expression + "))"
        elif part:
            unclosed = part.find("{{")
            if unclosed != -1:
                start = offset + unclosed
                raise PageError("expression {{ … }} non fermée", start, start + 2)
            fragment = vala_string(part)
        else:
            continue
        fragments.append(separator + fragment)
        length += len(separator) + len(fragment)
        separator = " +\n            "
        offset += len(part) + (4 if index % 2 else 0)
    if not separator:
        fragments.append('""')
        length += 2
    register = "" if route is None else f"""
    public static void register (ValaReborn.Application app) throws ValaReborn.RouteError {{
        app.add_page_route ({vala_string(route)}, {vala_string(title)},
            request => new ValaReborn.Mount (new {name} (), null, {prerender}), {mode});
    }}
"""
    suffix = ";\n    }\n" + register
    if code_start != len(source):
        mappings.append((code_start, length + len(suffix), len(code)))
    return "".join(fragments) + suffix + code + "}\n", mappings


def compile_page(path, output):
    source = path.read_text(encoding="utf-8")
    try:
        generated, _ = generate_page(source, path.name)
    except PageError as error:
        line = source.count("\n", 0, error.start) + 1
        raise ValueError(f"{path}:{line} : {error}") from None
    output.write_text(generated, encoding="utf-8")


if __name__ == "__main__":
    try:
        compile_page(Path(sys.argv[1]), Path(sys.argv[2]))
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from None
