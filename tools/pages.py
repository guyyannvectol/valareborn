"""Compile declarative HTML and Vala into native components and browser modules."""

import base64
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


MODES = {
    "Static": "STATIC",
    "InteractiveServer": "INTERACTIVE_SERVER",
    "InteractiveWebAssembly": "INTERACTIVE_WEBASSEMBLY",
    "InteractiveAuto": "INTERACTIVE_AUTO",
}
VALUE_DIRECTIVES = ("component", "page", "title", "rendermode", "prerender")
DIRECTIVES = (*VALUE_DIRECTIVES, "factory")
PRERENDER_VALUES = ("true", "false")
DIRECTIVE = re.compile(r"@(?:(?P<name>" + "|".join(VALUE_DIRECTIVES)
                       + r")[ \t]+(?P<value>.+)|(?P<flag>factory)[ \t]*)")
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
        name = (match["name"] or match["flag"]) if match else None
        if not name or name in directives:
            if for_completion:
                offset += len(line)
                continue
            raise PageError("directive de page inconnue ou dupliquée", offset, offset + len(directive))
        value = match["value"]
        if value is None:
            directives[name] = ""
            values[name] = (offset, offset + 1 + len(name))
        else:
            start = offset + match.start("value") + len(value) - len(value.lstrip())
            directives[name] = value.strip()
            values[name] = (start, start + len(directives[name]))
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


def generate_page(source, filename, *, for_completion=False, build_browser=False):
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
    use_factory = "factory" in directives
    if route is None:
        if use_factory:
            raise PageError("@factory s’utilise avec une route @page", *values["factory"])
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
    browser_properties = browser_asset = ""
    if build_browser and requested_mode in ("InteractiveWebAssembly", "InteractiveAuto"):
        browser_properties, browser_asset = build_wasm_page(
            source, filename, name, values["rendermode"], parts, bindings, code, code_start, use_factory)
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
    register = ""
    if route is not None:
        factory_parameter = ", owned Factory factory" if use_factory else ""
        mount = f"request => new ValaReborn.Mount (new {name} (), null, {prerender})"
        if use_factory:
            register = f"""
    public delegate {name}? Factory (ValaReborn.HttpRequest request);
"""
            mount = f"""request => {{
                var page = factory (request);
                return page == null ? null : new ValaReborn.Mount (page, null, {prerender});
            }}"""
        register += f"""
    public static void register (ValaReborn.Application app{factory_parameter}) throws ValaReborn.RouteError {{
{browser_asset}        app.add_page_route ({vala_string(route)}, {vala_string(title)},
            {mount}, {mode});
    }}
"""
    suffix = ";\n    }\n" + browser_properties + register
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


VALA_LITERAL = re.compile(r'//[^\n]*|/\*[\s\S]*?\*/|"""[\s\S]*?"""|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'')
WASM_FIELD = re.compile(r"(?:(?:private|public)\s+)?int\s+([a-zA-Z_]\w*)\s*(?:=\s*-?\s*[0-9]+)?\s*;")
WASM_METHOD = re.compile(r"(?:(?:private|public)\s+)?[\w?]+\s+[a-zA-Z_]\w*\s*\([^{};]*\)\s*\{")


def portable_members(code, offset, factory_page):
    # Mask comments and strings without moving positions used for diagnostics.
    masked = VALA_LITERAL.sub(lambda match: re.sub(r"[^\n]", " ", match[0]), code)
    if re.search(r"\boverride\s+string\s*\?\s+wasm_module\s*\{", masked):
        return None  # The application already supplies a module and its state contract.
    # Native creation initializes the state sent to the browser. The browser
    # restores that state directly and never runs the native constructor.
    constructor = re.compile(
        rf"(?:(?:public|private|internal|protected)\s+)?{re.escape(factory_page)}"
        r"(?:\s*\.\s*\w+)?\s*\([^{};]*\)\s*(?:throws\s+[\w.,\s]+)?\{"
    ) if factory_page else None
    field = None
    members = []
    cursor = 0
    while match := re.search(r"\S", masked[cursor:]):
        cursor += match.start()
        declaration = WASM_FIELD.match(masked, cursor)
        if declaration and field is None:
            field = declaration[1]
            cursor = declaration.end()
            continue
        native_constructor = constructor and constructor.match(masked, cursor)
        callable_member = native_constructor or WASM_METHOD.match(masked, cursor)
        if callable_member:
            depth = 1
            for brace in re.finditer(r"[{}]", masked[callable_member.end():]):
                depth += 1 if brace[0] == "{" else -1
                if depth == 0:
                    end = callable_member.end() + brace.end()
                    if not native_constructor:
                        members.append((code[cursor:end], offset + cursor))
                    cursor = end
                    break
            else:
                message = "constructeur non fermé" if native_constructor else "méthode WebAssembly non fermée"
                raise PageError(message, offset + cursor, offset + callable_member.end())
            continue
        raise PageError(
            "cette déclaration ne peut pas être compilée automatiquement en WebAssembly : "
            "utilisez au plus un champ int et des méthodes Vala portables",
            offset + cursor, offset + cursor + 1)
    return field, members


# The POSIX profile's int.to_string() pulls in stdio and WASI imports. Format the
# state and HTML as decimal without stdio, including the minimum signed int.
WASM_DECIMAL = """
private string vr_decimal (int value) {
    char digits[12];
    int start = 11;
    digits[start] = '\\0';
    uint magnitude = value < 0 ? 0U - (uint) value : (uint) value;
    do {
        digits[--start] = (char) ('0' + magnitude % 10);
        magnitude /= 10;
    } while (magnitude != 0);
    if (value < 0)
        digits[--start] = '-';
    return Posix.strdup ((string) ((char*) digits + start));
}
"""


def build_wasm_page(source, filename, name, mode_span, parts, bindings, code, code_start, use_factory):
    portable = portable_members(code, code_start or 0, name if use_factory else None)
    if portable is None:
        return "", ""
    field, methods = portable
    browser_source = []
    source_lines = {}
    next_line = 1

    def emit(text, offset=None):
        nonlocal next_line
        line_count = text.count("\n") + 1
        if offset is not None:
            original_line = source.count("\n", 0, offset) + 1
            source_lines.update((next_line + i, original_line + i) for i in range(line_count))
        next_line += line_count
        browser_source.append(text)

    emit("private struct VrPage {")
    emit(f"public int {field};" if field else "int unused;")
    for method, offset in methods:
        emit(method, offset)
    emit("public bool vr_handle (int vr_event, string vr_payload) {")
    emit("switch (vr_event) {")
    for event_id, (_, _, event, handler, offset) in enumerate(bindings, 1):
        if event != "@onclick":
            raise PageError("seul @onclick est pris en charge en WebAssembly automatique",
                            offset, offset + len(handler))
        emit(f'case {event_id}: if (vr_payload != "") return false; this.{handler} (); return true;', offset)
    emit("default: return false; }\n}")
    emit('public string vr_render () {\nreturn ""')
    for part, offset in parts:
        if offset is None:
            emit("+ " + vala_string(part))
        else:
            expression = part.strip()
            if not field or not re.fullmatch(
                    rf"(?:this\s*\.\s*)?{re.escape(field)}\s*\.\s*to_string\s*\(\s*\)", expression):
                raise PageError("le WebAssembly automatique attend une interpolation de type "
                                "{{ champ_entier.to_string () }}", offset, offset + len(part))
            emit(f"+ vr_decimal (this.{field})", offset)
    emit(";\n}\n}")
    initial = "{ int.parse (state) }" if field else "{ 0 }"
    serialized = f"vr_decimal (page.{field})" if field else '""'
    if field:
        emit(WASM_DECIMAL)
    canonical_state = "vr_decimal (int.parse (state))" if field else '""'
    emit(f"""
public bool vr_text_validate (string state) {{
    return state == {canonical_state};
}}
public string vr_text_view (string state) {{
    VrPage page = {initial};
    return page.vr_render ();
}}
public string? vr_text_dispatch (string state, int event_id, string payload) {{
    VrPage page = {initial};
    if (!page.vr_handle (event_id, payload))
        return null;
    return {serialized};
}}
""")
    wasm = compile_wasm("\n".join(browser_source), filename, source_lines, mode_span)
    encoded = base64.b64encode(wasm).decode("ascii")
    literals = " +\n            ".join(f'"{encoded[i:i + 96]}"' for i in range(0, len(encoded), 96))
    url = f"/_vr/pages/{name}.wasm"
    native_state = f"this.{field}.to_string ()" if field else '""'
    properties = f"""
    public override string? wasm_module {{ owned get {{ return "{url}"; }} }}
    public override string? browser_state_text {{ owned get {{ return {native_state}; }} }}
"""
    asset = f"""        app.add_asset ("{url}", "application/wasm", new GLib.Bytes.take (
            GLib.Base64.decode ({literals})));
"""
    return properties, asset


def compile_wasm(portable, filename, source_lines, mode_span):
    sysroot = Path(os.environ.get("WASI_SYSROOT", "/usr"))
    valac = shutil.which("valac")
    clang = shutil.which("clang")
    linker = next((path for name in ("wasm-ld", "wasm-ld-19", "wasm-ld-18", "wasm-ld-17")
                   if (path := shutil.which(name))), None)
    libdir = sysroot / "lib" / "wasm32-wasi"
    if not (valac and clang and linker and (libdir / "libc.a").is_file()):
        raise PageError("outils WebAssembly manquants : sur Debian, installez clang, lld et wasi-libc "
                        "(WASI_SYSROOT permet de choisir le sysroot)", *mode_span)
    with tempfile.TemporaryDirectory(prefix="valareborn-wasm-") as directory:
        build = Path(directory)
        (build / "page.vala").write_text(portable, encoding="utf-8")
        for command in (
            [valac, "--profile=posix", "--pkg=posix", "-C", "page.vala"],
            [clang, "--target=wasm32-wasi", f"--sysroot={sysroot.resolve()}",
             "-nostdlib", "-fwrapv", "-O2", "-c", "page.c", "-o", "page.o"],
            [linker, "--no-entry", "--export-memory", "--strip-all",
             "--export=vr_text_validate", "--export=vr_text_view", "--export=vr_text_dispatch",
             "--export=malloc", "--export=free", "page.o", "-L" + str(libdir.resolve()), "-lc",
             "-o", "page.wasm"],
        ):
            result = subprocess.run(command, cwd=build, capture_output=True, text=True)
            if result.returncode:
                diagnostics = re.sub(r"\bpage\.vala:(\d+)(?:\.[\d-]+)*",
                                     lambda match: f"{filename}:{source_lines.get(int(match[1]), '?')}",
                                     result.stderr.strip())
                raise PageError("échec de la compilation WebAssembly :\n" + diagnostics, *mode_span)
        wasm = (build / "page.wasm").read_bytes()
    # A browser instantiates these modules without any host imports. WASI libc
    # can introduce imports even when the linker reports no unresolved symbols.
    cursor = 8
    while cursor < len(wasm):
        section = wasm[cursor]
        cursor += 1
        size = shift = 0
        while True:
            byte = wasm[cursor]
            cursor += 1
            size |= (byte & 127) << shift
            if byte < 128:
                break
            shift += 7
        if section == 2 and wasm[cursor] != 0:
            raise PageError("le code WebAssembly utilise des fonctions système indisponibles "
                            "dans le navigateur", *mode_span)
        cursor += size
    return wasm


def compile_page(path, output):
    source = path.read_text(encoding="utf-8")
    try:
        generated, _ = generate_page(source, str(path), build_browser=True)
    except PageError as error:
        line = source.count("\n", 0, error.start) + 1
        raise ValueError(f"{path}:{line} : {error}") from None
    output.write_text(generated, encoding="utf-8")


if __name__ == "__main__":
    try:
        compile_page(Path(sys.argv[1]), Path(sys.argv[2]))
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from None
