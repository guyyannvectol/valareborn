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
DIRECTIVE = re.compile(r"@(" + "|".join(DIRECTIVES) + r")[ \t]+(.+)")
CODE_MARKER = r"^@code[ \t]*\{[ \t]*(?=\n|$)"
# Shared with the editor's HTML projection. Stop recovery at the next
# interpolation or HTML tag so one incomplete expression does not hide others.
INTERPOLATION = (
    r'\{\{(?:(?:"""(?:(?!""")[\s\S])*"""|"(?!\"\")(?:\\.|[^"\\\n])*"|'
    r"'(?:\\.|[^'\\\n])*'|/\*[\s\S]*?\*/|//[^\n]*\n|"
    r'''(?!\{\{|\}\}|</[a-zA-Z]|["']|/[/*])[\s\S])*?(\}\})|(?:(?!\{\{|</[a-zA-Z])[^\n])*)'''
)
EVENT_TAGS = {"@onclick": "button", "@onsubmit": "form"}
ATTRIBUTE_NAME = r"""[^\s"'<>/=]+"""
ATTRIBUTE_VALUE = r'''"([^"]*)"|'([^']*)'|[^\s"'=<>`]+'''
ATTRIBUTE = re.compile(rf"({ATTRIBUTE_NAME})(?:\s*=\s*(?:{ATTRIBUTE_VALUE}))?")
HTML_TOKEN = re.compile(
    r"<!--[\s\S]*?(?:-->|$)|<![^>]*>|<\?[^>]*>|"
    rf"<([a-zA-Z][^\s<>/]*)(?P<attrs>(?:\s+{ATTRIBUTE.pattern})*)\s*/?>"
)
RAW_TEXT = {"script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes"}


class PageError(ValueError):
    def __init__(self, message, start, end):
        super().__init__(message)
        self.start = start
        self.end = end


def split_page(source, *, for_completion=False):
    directives = {}
    values = {}
    offset = 0
    for line in source.splitlines(keepends=True):
        if not line.startswith("@"):
            break
        directive = line.rstrip("\r\n")
        match = DIRECTIVE.fullmatch(directive)
        if re.fullmatch(CODE_MARKER, directive):
            break
        if not match or match[1] in directives:
            if for_completion:
                offset += len(line)
                continue
            raise PageError("directive de page inconnue ou dupliquée", offset, offset + len(directive))
        value = match[2].strip()
        start = offset + match.start(2) + len(match[2]) - len(match[2].lstrip())
        directives[match[1]] = value
        values[match[1]] = (start, start + len(value))
        offset += len(line)
    markup = source[offset:]
    code_start = None
    code = ""
    marker = re.search(CODE_MARKER + r"(?:\n|$)", markup, re.M)
    if marker:
        code_start = offset + marker.end()
        markup, code = markup[:marker.start()], markup[marker.end():]
        trimmed = code.rstrip()
        if trimmed.endswith("\n}") or trimmed == "}":
            code = trimmed[:-1]
        elif not for_completion:
            start = offset + marker.start()
            raise PageError("le bloc @code doit se terminer par } sur sa propre ligne", start, start + 5)
    markup_start = offset + len(markup) - len(markup.lstrip())
    return directives, values, markup.lstrip() if for_completion else markup.strip(), markup_start, code, code_start


def vala_string(value):
    return json.dumps(value, ensure_ascii=False)


def event_bindings(markup, markup_start, interpolations, *, for_completion):
    lower_markup = markup.lower()
    if not any(event in lower_markup for event in EVENT_TAGS):
        return []
    # Treat interpolated Vala as opaque when looking for HTML attributes.
    masked = []
    offset = 0
    for match in interpolations:
        masked.extend((markup[offset:match.start()], "x" * len(match[0])))
        offset = match.end()
    masked.append(markup[offset:])
    html = "".join(masked)
    bindings = []
    manual = None
    offset = 0
    while token := HTML_TOKEN.search(html, offset):
        offset = token.end()
        if token[1] is None:
            continue
        tag = token[1].lower()
        attrs = list(ATTRIBUTE.finditer(html, *token.span("attrs")))
        events = [attr for attr in attrs if attr[1].lower() in EVENT_TAGS]
        if tag in EVENT_TAGS.values() and manual is None:
            manual = next((attr for attr in attrs if attr[1].lower() == "data-vr-event"), None)
        for attr in events:
            event = attr[1].lower()
            quoted = 2 if attr[2] is not None else 3
            start, end = attr.span(quoted)
            handler = markup[start:end]
            message = None
            if tag != EVENT_TAGS[event]:
                message = f"{event} s’utilise sur <{EVENT_TAGS[event]}>"
            elif len(events) > 1:
                message = f"{event} est dupliqué"
            elif not re.fullmatch(r"[a-zA-Z_][a-zA-Z_0-9]*", handler):
                message = f'{event} attend un nom de méthode entre guillemets'
            elif event == "@onclick" and any(a[1].lower() == "data-vr-payload" for a in attrs):
                message = "@onclick appelle une méthode sans argument"
            if message:
                if for_completion:
                    continue
                raise PageError(message, markup_start + attr.start(), markup_start + attr.end())
            bindings.append((attr.start(), attr.end(), event, handler, markup_start + start))
        if tag == "plaintext":
            break
        if tag in RAW_TEXT:
            closing = re.compile(rf"</{tag}(?=[\s/>])[^>]*>", re.I)
            match = closing.search(html, offset)
            offset = match.end() if match else len(html)
    if bindings and manual is not None and not for_completion:
        raise PageError("utilisez les liaisons déclaratives ou data-vr-event dans cette page",
                        markup_start + manual.start(), markup_start + manual.end())
    return bindings


def generate_page(source, filename, *, for_completion=False):
    directives, values, markup, markup_start, code, code_start = split_page(
        source, for_completion=for_completion
    )
    name = directives.get("component", "")
    if not re.fullmatch(r"[A-Z][A-Za-z0-9_]*", name):
        if not for_completion:
            raise PageError("@component doit déclarer un nom de classe Vala", *values.get("component", (0, 0)))
        name = "EditorPage"
    if for_completion:
        # Route registration is irrelevant to completion, even with an unfinished header.
        directives = {}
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
    separator = ""
    parts = []
    offset = 0
    interpolations = list(re.finditer(INTERPOLATION, markup))
    for match in interpolations:
        if not match[1] and not for_completion:
            start = markup_start + match.start()
            raise PageError("expression {{ … }} non fermée", start, start + 2)
    bindings = event_bindings(markup, markup_start, interpolations, for_completion=for_completion)
    replacements = [
        (match.start(), match.end(), markup[match.start() + 2:match.end() - (2 if match[1] else 0)],
         markup_start + match.start() + 2)
        for match in interpolations
    ]
    replacements.extend((start, end, f'data-vr-event="{event_id}"', None)
                        for event_id, (start, end, _, _, _) in enumerate(bindings, 1))
    literals = []
    for start, end, text, expression_start in sorted(replacements):
        literals.append(markup[offset:start])
        if expression_start is None:
            literals.append(text)
        else:
            parts.extend((("".join(literals), None), (text, expression_start)))
            literals.clear()
        offset = end
    literals.append(markup[offset:])
    parts.append(("".join(literals), None))
    for part, expression_start in parts:
        if expression_start is not None:
            expression = part if for_completion else part.strip()
            if not for_completion and not expression:
                raise PageError("expression {{ … }} vide", expression_start - 2, expression_start + len(part) + 2)
            if not for_completion:
                expression_start += len(part) - len(part.lstrip())
            wrapper = "GLib.Markup.escape_text (("
            mappings.append((expression_start, length + len(separator) + len(wrapper), len(expression)))
            fragment = wrapper + expression + "))"
        elif part:
            fragment = vala_string(part)
        else:
            continue
        fragments.append(separator + fragment)
        length += len(separator) + len(fragment)
        separator = " +\n            "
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
    if bindings:
        suffix += """
    public override bool dispatch_payload (int event_id, string payload) {
        switch (event_id) {
"""
        for event_id, (_, _, event, handler, start) in enumerate(bindings, 1):
            suffix += f"        case {event_id}:\n"
            if event == "@onclick":
                suffix += '            if (payload != "")\n                return false;\n'
            suffix += "            this."
            mappings.append((start, length + len(suffix), len(handler)))
            argument = "payload" if event == "@onsubmit" else ""
            suffix += f"{handler} ({argument});\n            return true;\n"
        suffix += """        default:
            return base.dispatch_payload (event_id, payload);
        }
    }
"""
    if code_start is not None:
        mappings.append((code_start, length + len(suffix), len(code)))
    closing = "\n}\n" if for_completion else "}\n"
    return "".join(fragments) + suffix + code + closing, mappings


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
