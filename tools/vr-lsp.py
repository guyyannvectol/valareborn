#!/usr/bin/env python3
"""Lightweight shared LSP server for ValaReborn declarative pages (.vr).

Reuses tools/pages.py, valac and vala-language-server without Node.js or CoC.
Works with Neovim (vim.lsp.start), classic Vim (vim-lsp), and any LSP client.
"""

from __future__ import annotations

import argparse
import atexit
import json
import os
from pathlib import Path
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time
from typing import Any
from urllib.parse import unquote, urlparse
from urllib.request import url2pathname

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from pages import (  # noqa: E402
    CODE_MARKER,
    DIRECTIVES,
    INTERPOLATION,
    LOOP_LINE,
    MODES,
    PRERENDER_VALUES,
    PageError,
    generate_page,
)

HEADER_PATTERN = re.compile(
    r"^(?:@(?!code\b|if\b|else\b|endif\b|foreach\b|endforeach\b)[^\n]*(?:\n|$))*"
)
CODE_MARKER_RE = re.compile(CODE_MARKER + r"(?:\n|$)", re.M)
INTERPOLATION_RE = re.compile(INTERPOLATION)
LOOP_LINE_RE = re.compile(LOOP_LINE, re.M)
VALA_LITERAL_RE = re.compile(
    r'//[^\n]*(\n|$)|/\*[\s\S]*?(\*/|$)|"""[\s\S]*?("""|$)|'
    r'"(?:\\[^\n]|[^"\\\n])*\\?("|(?=\n|$))|'
    r"'(?:\\[^\n]|[^'\\\n])*\\?('|(?=\n|$))"
)

DIRECTIVE_DOCS = {
    "@component": "Déclare le nom de classe Vala du composant généré (ex. `@component CounterPage`).",
    "@page": "Associe le composant à une route HTTP (ex. `@page \"/compteur/\"`).",
    "@title": "Définit le titre HTML `<title>` de la page associée à `@page`.",
    "@rendermode": "Choisit le mode de rendu : `Static`, `InteractiveServer`, `InteractiveWebAssembly` ou `InteractiveAuto`.",
    "@prerender": "Active (`true`) ou désactive (`false`) le prérendu HTML côté serveur.",
    "@state": "Déclare une collection typée synchronisée en WebAssembly (`@state items v1`).",
    "@factory": "Génère un délégué `Factory` pour instancier la page avec des paramètres de route ou des services.",
    "@if": "Bloc conditionnel serveur/Wasm terminé par `@endif` (avec `@else` facultatif).",
    "@else": "Branche alternative d’un bloc `@if`.",
    "@endif": "Ferme un bloc `@if`.",
    "@foreach": "Boucle sur une collection (`@foreach item in items`) terminée par `@endforeach`.",
    "@endforeach": "Ferme un bloc `@foreach`.",
    "@code": "Bloc Vala contenant les champs, constructeurs et méthodes du composant.",
}

VR_GLOBAL_ATTRS = [
    ("data-vr-focus", "Clé stable pour restaurer le focus après le rendu."),
    ("data-vr-state", "Élément dont le texte est mis à jour en mode WebAssembly."),
]

VR_TAG_ATTRS = {
    "button": [
        ("@onclick", "Méthode Vala appelée au clic."),
        ("data-vr-event", "Identifiant entier de l’événement ValaReborn."),
        ("data-vr-payload", "Valeur transmise avec l’événement."),
        ("data-vr-fetch", "Sélecteur d’élément dont la valeur est envoyée au clic."),
    ],
    "form": [
        ("@onsubmit", "Méthode Vala recevant la valeur du champ `vr-payload`."),
        ("data-vr-event", "Identifiant entier de l’événement ValaReborn."),
    ],
    "input": [
        ("@bind", "Liaison bidirectionnelle sur l’événement `change` (`string` ou `bool` pour checkbox)."),
        ("@bind:input", "Liaison bidirectionnelle à chaque saisie (`input`)."),
        ("@bind:after", "Méthode Vala appelée après la mise à jour du champ lié."),
        ("data-vr-event", "Identifiant entier de l’événement ValaReborn."),
        ("data-vr-bind", "Déclencheur de liaison (`change` ou `input`)."),
    ],
    "textarea": [
        ("@bind", "Liaison bidirectionnelle sur l’événement `change`."),
        ("@bind:input", "Liaison bidirectionnelle à chaque saisie (`input`)."),
        ("@bind:after", "Méthode Vala appelée après la mise à jour du champ lié."),
    ],
    "select": [
        ("@bind", "Liaison bidirectionnelle sur l’événement `change`."),
        ("@bind:input", "Liaison bidirectionnelle à chaque saisie (`input`)."),
        ("@bind:after", "Méthode Vala appelée après la mise à jour du champ lié."),
    ],
    "a": [
        ("data-vr-full-load", "Force une navigation HTTP classique sans navigation améliorée."),
    ],
}

HTML_VOID_TAGS = {
    "area", "base", "br", "col", "embed", "hr", "img", "input",
    "link", "meta", "param", "source", "track", "wbr",
}

HTML_TAGS = (
    "a", "article", "aside", "br", "button", "code", "details", "dialog",
    "div", "em", "fieldset", "figure", "figcaption", "footer", "form",
    "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "img", "input",
    "label", "legend", "li", "main", "nav", "ol", "option", "output",
    "p", "pre", "section", "select", "small", "span", "strong", "summary",
    "table", "tbody", "td", "textarea", "tfoot", "th", "thead", "tr", "ul",
)

HTML_GLOBAL_ATTRS = (
    "id", "class", "role", "title", "hidden", "tabindex",
    "aria-label", "aria-live", "aria-hidden",
)

HTML_TAG_ATTRS = {
    "a": ("href", "target", "rel"),
    "button": ("type", "name", "value", "disabled"),
    "form": ("method", "action", "enctype", "novalidate"),
    "img": ("src", "alt", "width", "height", "loading"),
    "input": ("type", "name", "value", "placeholder", "required", "disabled",
              "checked", "maxlength", "minlength", "min", "max", "step", "autocomplete"),
    "label": ("for",),
    "option": ("value", "selected", "disabled"),
    "select": ("name", "required", "disabled", "multiple"),
    "textarea": ("name", "rows", "cols", "placeholder", "required", "disabled", "maxlength"),
}

VALA_ATTR_NAMES = {"@onclick", "@onsubmit", "@bind", "@bind:input", "@bind:after"}

# LSP CompletionItemKind constants
KIND_TEXT = 1
KIND_PROPERTY = 10
KIND_KEYWORD = 14
KIND_SNIPPET = 15


def utf16_len(text: str) -> int:
    return len(text.encode("utf-16-le")) // 2


def utf16_to_index(line_text: str, utf16_col: int) -> int:
    if utf16_col <= 0:
        return 0
    units = 0
    for idx, ch in enumerate(line_text):
        step = 2 if ord(ch) > 0xFFFF else 1
        if units + step > utf16_col:
            return idx
        units += step
        if units == utf16_col:
            return idx + 1
    return len(line_text)


def line_starts(text: str) -> list[int]:
    starts = [0]
    for match in re.finditer("\n", text):
        starts.append(match.end())
    return starts


def position_to_offset(text: str, line: int, character: int) -> int:
    starts = line_starts(text)
    if line < 0:
        return 0
    if line >= len(starts):
        return len(text)
    start = starts[line]
    end = starts[line + 1] - 1 if line + 1 < len(starts) else len(text)
    return start + utf16_to_index(text[start:end], character)


def offset_to_position(text: str, offset: int) -> dict[str, int]:
    offset = max(0, min(offset, len(text)))
    starts = line_starts(text)
    lo, hi = 0, len(starts) - 1
    while lo <= hi:
        mid = (lo + hi) // 2
        if starts[mid] <= offset:
            lo = mid + 1
        else:
            hi = mid - 1
    line = max(0, hi)
    return {"line": line, "character": utf16_len(text[starts[line]:offset])}


def make_range(text: str, start: int, end: int) -> dict[str, Any]:
    return {
        "start": offset_to_position(text, start),
        "end": offset_to_position(text, end),
    }


def uri_to_path(uri: str | None) -> Path | None:
    if not uri or not uri.startswith("file://"):
        return None
    parsed = urlparse(uri)
    return Path(url2pathname(unquote(parsed.path)))


def path_to_uri(path: Path) -> str:
    return path.resolve().as_uri()


def in_vala_literal(prefix: str) -> bool:
    for match in VALA_LITERAL_RE.finditer(prefix):
        if match.end() == len(prefix):
            return not any(match.groups())
    return False


def discover_vala_options(root_dir: Path | None = None, extra_packages: list[str] | None = None) -> list[str]:
    options: list[str] = []
    env_vapidir = os.environ.get("VR_VAPIDIR", "").strip()
    if env_vapidir and (Path(env_vapidir) / "valareborn.vapi").is_file():
        options = [f"--vapidir={env_vapidir}", "--pkg=valareborn"]
    if not options and root_dir is not None:
        candidates = [
            (root_dir / "build", root_dir / "src"),
            (root_dir / "build" / "subprojects" / "valareborn", root_dir / "subprojects" / "valareborn" / "src"),
        ]
        for vapi_dir, deps_dir in candidates:
            if (vapi_dir / "valareborn.vapi").is_file():
                options = [f"--vapidir={vapi_dir}", "--pkg=valareborn"]
                deps_file = deps_dir / "valareborn.deps"
                if deps_file.is_file():
                    for line in deps_file.read_text(encoding="utf-8").splitlines():
                        dep = line.strip()
                        if dep and not dep.startswith("#"):
                            options.append(f"--pkg={dep}")
                break
    if not options:
        try:
            res = subprocess.run(
                ["pkg-config", "--variable=vapidir", "valareborn"],
                capture_output=True, text=True, timeout=3, check=True,
            )
            directory = res.stdout.strip()
            if directory and (Path(directory) / "valareborn.vapi").is_file():
                options = [f"--vapidir={directory}", "--pkg=valareborn"]
        except (OSError, subprocess.SubprocessError):
            pass
    if options and extra_packages:
        for pkg in dict.fromkeys(extra_packages):
            if pkg != "valareborn" and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.+-]*", pkg):
                options.append(f"--pkg={pkg}")
    return options


def discover_project_sources(
    root_dir: Path | None,
    active_path: Path | None,
    explicit_sources: list[str] | None = None,
    *,
    auto_discover: bool = True,
    max_files: int = 32,
) -> list[Path]:
    if root_dir is None or not root_dir.is_dir():
        return []
    root = root_dir.resolve()
    active = active_path.resolve() if active_path is not None else None

    if explicit_sources:
        found: list[Path] = []
        seen: set[Path] = set()
        for rel in explicit_sources:
            candidate = (root / rel).resolve()
            if (
                candidate != active
                and candidate not in seen
                and candidate.is_relative_to(root)
                and candidate.suffix in (".vala", ".vr")
                and candidate.is_file()
            ):
                seen.add(candidate)
                found.append(candidate)
        return found

    if not auto_discover:
        return []

    # Skip auto-discovery inside the ValaReborn framework repository itself.
    if (root / "src" / "application.vala").is_file() and (root / "tools" / "pages.py").is_file():
        return []

    skip_dirs = {".git", "build", "subprojects", "tests", "dist", "node_modules", "site", "editors"}
    found = []
    for current, dirs, files in os.walk(root):
        dirs[:] = sorted(d for d in dirs if d not in skip_dirs and not d.startswith("."))
        for name in sorted(files):
            if not name.endswith((".vala", ".vr")):
                continue
            candidate = (Path(current) / name).resolve()
            if candidate == active:
                continue
            found.append(candidate)
            if len(found) >= max_files:
                return found
    return found


def compute_diagnostics(
    source: str,
    filename: str,
    vala_opts: list[str],
    *,
    run_valac: bool = True,
    companion_sources: list[Path] | None = None,
    open_documents: dict[Path, str] | None = None,
) -> list[dict[str, Any]]:
    try:
        generated, mappings = generate_page(source, filename, for_completion=False, build_browser=False)
    except PageError as error:
        return [{
            "range": make_range(source, error.start, max(error.end, error.start + 1)),
            "severity": 1,
            "source": "ValaReborn",
            "message": str(error),
        }]

    if not run_valac or not vala_opts or not mappings or not shutil.which("valac"):
        return []

    gen_starts = line_starts(generated)
    with tempfile.TemporaryDirectory(prefix="valareborn-vrlsp-diag-") as directory:
        path = Path(directory) / "page.vala"
        path.write_text(generated, encoding="utf-8")
        inputs = [str(path)]
        for idx, dep in enumerate(companion_sources or ()):
            if dep.suffix == ".vr":
                try:
                    raw = (
                        open_documents[dep]
                        if open_documents and dep in open_documents
                        else dep.read_text(encoding="utf-8")
                    )
                    companion_vala, _ = generate_page(raw, str(dep), for_completion=False, build_browser=False)
                except (OSError, UnicodeError, PageError):
                    continue
                comp_path = Path(directory) / f"companion-{idx}.vala"
                comp_path.write_text(companion_vala, encoding="utf-8")
                inputs.append(str(comp_path))
            elif dep.suffix == ".vala" and dep.is_file():
                inputs.append(str(dep))
        try:
            result = subprocess.run(
                [
                    "valac", "--ccode", "--library=vr_editor", "--no-color",
                    "-D", "VR_TEST_BUILD",
                    f"--directory={directory}", *vala_opts, *inputs,
                ],
                capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=5,
            )
        except (OSError, subprocess.SubprocessError):
            return []

    pattern = re.compile(
        re.escape(str(path)) + r":(\d+)\.(\d+)(?:-(\d+)\.(\d+))?: (error|warning): (.*)"
    )
    diagnostics: list[dict[str, Any]] = []
    for line in result.stderr.splitlines():
        match = pattern.fullmatch(line)
        if not match:
            continue
        row, col, end_row, end_col, severity, message = match.groups()
        r_idx = int(row) - 1
        er_idx = int(end_row or row) - 1
        if r_idx >= len(gen_starts) or er_idx >= len(gen_starts):
            continue
        start = gen_starts[r_idx] + int(col) - 1
        end = gen_starts[er_idx] + int(end_col or col)
        for original, projected, length in mappings:
            if start <= projected + length and end > projected:
                orig_start = original + max(start - projected, 0)
                orig_end = original + min(end - projected, length)
                diagnostics.append({
                    "range": make_range(source, orig_start, max(orig_end, orig_start + 1)),
                    "severity": 2 if severity == "warning" else 1,
                    "source": "valac",
                    "message": message,
                })
                break
    return diagnostics


def make_item(
    label: str,
    kind: int,
    text_range: dict[str, Any],
    *,
    insert_text: str | None = None,
    snippet: str | None = None,
    snippet_support: bool = False,
    detail: str | None = None,
    documentation: str | None = None,
    filter_text: str | None = None,
) -> dict[str, Any]:
    use_snippet = bool(snippet and snippet_support)
    new_text = snippet if use_snippet else (insert_text if insert_text is not None else label)
    item: dict[str, Any] = {
        "label": label,
        "kind": kind,
        "textEdit": {"range": text_range, "newText": new_text},
        "insertTextFormat": 2 if use_snippet else 1,
    }
    if detail:
        item["detail"] = detail
    if documentation:
        item["documentation"] = {"kind": "markdown", "value": documentation}
    if filter_text:
        item["filterText"] = filter_text
    return item


def complete_directives(
    source: str,
    line_start: int,
    offset: int,
    header_before: str,
    in_header: bool,
    has_code_block: bool,
    *,
    snippet_support: bool,
) -> list[dict[str, Any]]:
    prefix = source[line_start:offset]
    nl = source.find("\n", offset)
    line_end = len(source) if nl < 0 else nl
    raw_line = source[line_start:line_end]
    line = raw_line.rstrip()

    can_insert_code = (
        not has_code_block
        and not source[line_end:].strip()
        and (not prefix or prefix.startswith("@"))
        and ("@code".startswith(line) or bool(re.fullmatch(r"@code[ \t]*\{(?:[ \t]*\})?", line)))
    )
    code_items: list[dict[str, Any]] = []
    if can_insert_code and (prefix or header_before):
        lead = "\n" if (in_header and header_before) else ""
        code_items.append(make_item(
            "@code",
            KIND_KEYWORD,
            make_range(source, line_start, line_end),
            insert_text=f"{lead}@code {{\n    \n}}",
            snippet=f"{lead}@code {{\n\t$0\n}}",
            snippet_support=snippet_support,
            documentation=DIRECTIVE_DOCS["@code"],
            filter_text="@code {",
        ))

    directive_match = re.match(r"^@(\w+)[ \t]+", prefix)
    if in_header and directive_match:
        dname = directive_match.group(1)
        val_start = line_start + len(re.match(r"^@\w+[ \t]*", raw_line).group(0))
        if val_start > offset:
            return code_items
        val_tail = source[val_start:line_end].rstrip()
        val_end = max(offset, val_start + len(val_tail))
        val_range = make_range(source, val_start, val_end)
        value_map: dict[str, list[tuple[str, str | None, str | None]]] = {
            "component": [("NomDeComposant", "NomDeComposant", "${1:NomDeComposant}")],
            "page": [('"/chemin/"', '"/chemin/"', '"/${1:chemin}/"')],
            "title": [('"Titre"', '"Titre"', '"${1:Titre}"')],
            "rendermode": [(m, m, None) for m in MODES],
            "prerender": [(p, p, None) for p in PRERENDER_VALUES],
            "state": [("collection v1", "collection v1", "${1:collection} ${2:v1}")],
        }
        if dname in value_map:
            return [
                make_item(
                    label, KIND_KEYWORD, val_range,
                    insert_text=plain, snippet=snip,
                    snippet_support=snippet_support,
                    detail=f"@{dname}",
                )
                for label, plain, snip in value_map[dname]
            ]
        return code_items

    if not re.fullmatch(r"@\w*", prefix) and prefix != "":
        return code_items
    name_tail = re.match(r"\w*", source[offset:line_end]).group(0)
    name_end = offset + len(name_tail)
    if not prefix and line_start < len(source) and source[line_start] != "\n":
        return code_items
    if not in_header:
        return code_items

    has_value = bool(source[name_end:line_end].strip())
    used = {
        m.group(1) or m.group(2)
        for m in re.finditer(r"^@(\w+)[ \t]|^@(factory)\r?$", header_before, re.M)
    }
    snippets = {
        "component": ("@component ", "@component ${1:NomDeComposant}"),
        "page": ('@page "/"', '@page "/${1:chemin}/"'),
        "title": ('@title ""', '@title "${1:Titre}"'),
        "rendermode": ("@rendermode ", "@rendermode ${1|" + ",".join(MODES) + "|}"),
        "prerender": ("@prerender ", "@prerender ${1|" + ",".join(PRERENDER_VALUES) + "|}"),
        "state": ("@state ", "@state ${1:collection} ${2:v1}"),
    }
    items: list[dict[str, Any]] = []
    edit_range = make_range(source, line_start, name_end)
    for name in DIRECTIVES:
        if name in used:
            continue
        label = "@" + name
        plain, snip = (label, None) if has_value else snippets.get(name, (label, None))
        items.append(make_item(
            label, KIND_KEYWORD, edit_range,
            insert_text=plain, snippet=snip,
            snippet_support=snippet_support,
            documentation=DIRECTIVE_DOCS.get(label),
        ))
    return items + code_items


def complete_html(
    source: str,
    masked: str,
    offset: int,
    *,
    snippet_support: bool,
) -> list[dict[str, Any]]:
    # Check if cursor is inside a tag opening `<...`
    last_lt = masked.rfind("<", 0, offset)
    last_gt = masked.rfind(">", 0, offset)
    if last_lt == -1 or last_gt > last_lt:
        return []

    fragment = masked[last_lt:offset]
    # Closing tag completion: `</...`
    close_match = re.fullmatch(r"</([a-zA-Z0-9]*)", fragment)
    if close_match:
        typed = close_match.group(1).lower()
        stack: list[str] = []
        for m in re.finditer(r"<(/?)([a-zA-Z][a-zA-Z0-9]*)(?:\s[^>]*)?(/?)>", masked[:last_lt]):
            is_close, tag, self_close = m.group(1), m.group(2).lower(), m.group(3)
            if is_close:
                if stack and stack[-1] == tag:
                    stack.pop()
            elif not self_close and tag not in HTML_VOID_TAGS:
                stack.append(tag)
        candidates = [stack[-1]] if stack else list(HTML_TAGS)
        edit_range = make_range(source, last_lt + 2, offset)
        return [
            make_item(f"</{tag}>", KIND_KEYWORD, edit_range, insert_text=f"{tag}>")
            for tag in candidates
            if tag.startswith(typed)
        ]

    # Opening tag name: `<but`
    tag_match = re.fullmatch(r"<([a-zA-Z0-9]*)", fragment)
    if tag_match:
        typed = tag_match.group(1).lower()
        edit_range = make_range(source, last_lt + 1, offset)
        items: list[dict[str, Any]] = []
        for tag in HTML_TAGS:
            if not tag.startswith(typed):
                continue
            if tag in HTML_VOID_TAGS:
                plain, snip = tag, f"{tag}>$0"
            else:
                plain, snip = tag, f"{tag}>$0</{tag}>"
            items.append(make_item(
                tag, KIND_KEYWORD, edit_range,
                insert_text=plain, snippet=snip,
                snippet_support=snippet_support,
                detail="balise HTML",
            ))
        return items

    # Inside tag attributes: `<button @on` or `<input `
    open_tag_match = re.match(r"<([a-zA-Z][a-zA-Z0-9]*)\s+", fragment)
    if not open_tag_match:
        return []
    tag_name = open_tag_match.group(1).lower()
    # Ensure cursor is not inside a quoted attribute value.
    after_tag = fragment[open_tag_match.end():]
    in_quote: str | None = None
    for ch in after_tag:
        if in_quote:
            if ch == in_quote:
                in_quote = None
        elif ch in ('"', "'"):
            in_quote = ch
    if in_quote is not None:
        return []

    attr_match = re.search(r"([@a-zA-Z0-9_:-]*)$", after_tag)
    typed_attr = attr_match.group(1) if attr_match else ""
    attr_start = offset - len(typed_attr)
    edit_range = make_range(source, attr_start, offset)

    items = []
    seen: set[str] = set()
    for name, doc in VR_TAG_ATTRS.get(tag_name, []) + VR_GLOBAL_ATTRS:
        if typed_attr and not name.lower().startswith(typed_attr.lower()):
            continue
        seen.add(name)
        items.append(make_item(
            name, KIND_PROPERTY, edit_range,
            insert_text=f'{name}=""',
            snippet=f'{name}="${{1}}"',
            snippet_support=snippet_support,
            detail="ValaReborn",
            documentation=doc,
        ))
    for name in HTML_TAG_ATTRS.get(tag_name, ()) + HTML_GLOBAL_ATTRS:
        if name in seen:
            continue
        if typed_attr and not name.lower().startswith(typed_attr.lower()):
            continue
        seen.add(name)
        is_bool = name in ("required", "disabled", "checked", "selected", "multiple", "hidden", "novalidate")
        items.append(make_item(
            name, KIND_PROPERTY, edit_range,
            insert_text=name if is_bool else f'{name}=""',
            snippet=None if is_bool else f'{name}="${{1}}"',
            snippet_support=snippet_support,
            detail="HTML",
        ))
    return items


def inside_vala_attribute(source: str, masked: str, offset: int) -> str | None:
    """Return prefix inside @onclick/@onsubmit/@bind* quoted attribute value if cursor is inside one."""
    last_lt = masked.rfind("<", 0, offset)
    last_gt = masked.rfind(">", 0, offset)
    if last_lt == -1 or last_gt > last_lt:
        return None
    fragment = source[last_lt:offset]
    match = re.search(r'(@(?:onclick|onsubmit|bind(?::input|:after)?))\s*=\s*(["\'])([^"\']*)$', fragment)
    if match and match.group(1).lower() in VALA_ATTR_NAMES:
        return match.group(3)
    return None


def analyze_context(
    source: str,
    offset: int,
    *,
    snippet_support: bool = False,
) -> dict[str, Any]:
    line_start = 0 if offset == 0 else source.rfind("\n", 0, offset) + 1
    header = HEADER_PATTERN.match(source).group(0)
    code_match = CODE_MARKER_RE.search(source, len(header))
    markup_end = code_match.start() if code_match else len(source)

    # 1. Inside @code { ... }
    if code_match and code_match.group(0).endswith("\n") and offset >= code_match.end():
        code_start = code_match.end()
        tail = source[code_start:]
        end_match = re.search(r"^\}[ \t\n]*$", tail) or re.search(r"\n\}[ \t\n]*$", tail)
        if end_match:
            closing = code_start + end_match.start() + (1 if end_match.group(0).startswith("\n") else 0)
        else:
            closing = len(source)
        if offset <= closing:
            return {"kind": "vala", "vala_prefix": source[code_start:offset]}
        return {"kind": "none"}

    # 2. Inside {{ ... }} interpolation
    markup = source[len(header):markup_end]
    for expr in INTERPOLATION_RE.finditer(markup):
        start = len(header) + expr.start()
        closing_len = 2 if expr.group(1) else 0
        if start + 2 <= offset <= start + len(expr.group(0)) - closing_len:
            return {"kind": "vala", "vala_prefix": source[start + 2:offset]}

    # 3. Directives & control blocks (@if/@foreach/@code)
    header_before = source[:line_start]
    in_header = line_start <= len(header)
    directives = complete_directives(
        source, line_start, offset, header_before, in_header,
        bool(code_match and markup_end != line_start),
        snippet_support=snippet_support,
    )
    state_match = re.search(r"^@state[ \t]+([a-zA-Z_]\w*)", header, re.M)
    state_field = state_match.group(1) if state_match else None
    loop_prefix = re.fullmatch(r"([ \t]*)(@\w*)", source[line_start:offset])
    if loop_prefix and (not in_header or line_start == len(header)):
        indent, typed = loop_prefix.groups()
        tail_word = re.match(r"\w*", source[offset:]).group(0)
        end = offset + len(tail_word)
        edit_range = make_range(source, line_start + len(indent), end)
        collection_plain = state_field or "collection"
        collection_snip = state_field or "${2:collection}"
        blocks = [
            ("@if", "@if condition\n\n@endif", "@if ${1:condition}\n\t$0\n@endif"),
            ("@else", "@else", None),
            ("@endif", "@endif", None),
            ("@foreach", f"@foreach item in {collection_plain}\n\n@endforeach",
             f"@foreach ${{1:item}} in {collection_snip}\n\t$0\n@endforeach"),
            ("@endforeach", "@endforeach", None),
        ]
        for label, plain, snip in blocks:
            if label.startswith(typed):
                directives.append(make_item(
                    label, KIND_KEYWORD, edit_range,
                    insert_text=plain, snippet=snip,
                    snippet_support=snippet_support,
                    documentation=DIRECTIVE_DOCS.get(label),
                ))

    if directives and offset != line_start:
        return {"kind": "directive", "items": directives}
    if offset < len(header) or offset > markup_end:
        return {"kind": "directive", "items": directives} if directives else {"kind": "none"}

    # 4. Mask non-HTML parts and check declarative Vala attributes or HTML tags/attributes
    def mask_fn(m: re.Match[str] | str) -> str:
        s = m if isinstance(m, str) else m.group(0)
        return re.sub(r"[^\n]", " ", s)

    masked = (
        mask_fn(header)
        + LOOP_LINE_RE.sub(mask_fn, INTERPOLATION_RE.sub(mask_fn, markup))
        + mask_fn(source[markup_end:])
    )
    attr_vala = inside_vala_attribute(source, masked, offset)
    if attr_vala is not None:
        return {"kind": "vala", "vala_prefix": attr_vala, "in_attribute": True}

    html_items = complete_html(source, masked, offset, snippet_support=snippet_support)
    return {"kind": "html", "items": directives + html_items}


class VlsBridge:
    """Lazy, lightweight JSON-RPC bridge to vala-language-server for projected .vr pages."""

    def __init__(self, vls_cmd: list[str], timeout: float = 15.0):
        self.vls_cmd = vls_cmd
        self.timeout = timeout
        self.proc: subprocess.Popen[bytes] | None = None
        self.tmp_dir: Path | None = None
        self.next_id = 1
        self.sequence = 0
        self.failed = False
        self._buf = bytearray()
        atexit.register(self.dispose)

    def _send(self, payload: dict[str, Any]) -> None:
        assert self.proc is not None and self.proc.stdin is not None
        raw = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        header = f"Content-Length: {len(raw)}\r\n\r\n".encode("ascii")
        self.proc.stdin.write(header + raw)
        self.proc.stdin.flush()

    def _read_message(self, deadline: float) -> dict[str, Any] | None:
        assert self.proc is not None and self.proc.stdout is not None
        fd = self.proc.stdout.fileno()
        while True:
            sep = self._buf.find(b"\r\n\r\n")
            if sep != -1:
                header_bytes = bytes(self._buf[:sep]).decode("ascii", errors="replace")
                length = None
                for line in header_bytes.split("\r\n"):
                    if line.lower().startswith("content-length:"):
                        length = int(line.split(":", 1)[1].strip())
                        break
                if length is None:
                    del self._buf[:sep + 4]
                    continue
                body_start = sep + 4
                body_end = body_start + length
                if len(self._buf) >= body_end:
                    body = bytes(self._buf[body_start:body_end])
                    del self._buf[:body_end]
                    return json.loads(body.decode("utf-8"))

            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return None
            ready, _, _ = select.select([fd], [], [], remaining)
            if not ready:
                return None
            chunk = os.read(fd, 65536)
            if not chunk:
                return None
            self._buf.extend(chunk)

    def _request(self, method: str, params: dict[str, Any]) -> Any:
        req_id = self.next_id
        self.next_id += 1
        self._send({"jsonrpc": "2.0", "id": req_id, "method": method, "params": params})
        deadline = time.monotonic() + self.timeout
        while True:
            msg = self._read_message(deadline)
            if msg is None:
                return None
            if msg.get("id") == req_id:
                if "error" in msg:
                    return None
                return msg.get("result")
            # Ignore notifications or server requests while waiting for our response.
            if "id" in msg and "method" in msg:
                self._send({"jsonrpc": "2.0", "id": msg["id"], "result": None})

    def ensure_started(self) -> bool:
        if self.failed:
            return False
        if self.proc is not None and self.proc.poll() is None:
            return True
        if not self.vls_cmd or not shutil.which(self.vls_cmd[0]):
            self.failed = True
            return False
        self.tmp_dir = Path(tempfile.mkdtemp(prefix="valareborn-vr-vls-"))
        self._buf.clear()
        try:
            self.proc = subprocess.Popen(
                self.vls_cmd,
                cwd=self.tmp_dir,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
            )
        except OSError:
            self.failed = True
            return False
        init_result = self._request("initialize", {
            "processId": os.getpid(),
            "rootUri": path_to_uri(self.tmp_dir),
            "capabilities": {
                "textDocument": {
                    "completion": {"completionItem": {"snippetSupport": True}},
                }
            },
        })
        if init_result is None:
            self.dispose()
            self.failed = True
            return False
        self._send({"jsonrpc": "2.0", "method": "initialized", "params": {}})
        return True

    def _prepare_companions(
        self,
        companion_sources: list[Path] | None,
        open_documents: dict[Path, str] | None,
    ) -> tuple[list[str], list[Path], dict[str, dict[str, Any]]]:
        assert self.tmp_dir is not None
        extra_args: list[str] = []
        temp_files: list[Path] = []
        companion_map: dict[str, dict[str, Any]] = {}
        for idx, dep in enumerate(companion_sources or ()):
            if dep.suffix == ".vr":
                try:
                    raw = (
                        open_documents[dep]
                        if open_documents and dep in open_documents
                        else dep.read_text(encoding="utf-8")
                    )
                    comp_vala, comp_mappings = generate_page(
                        raw, str(dep), for_completion=True, build_browser=False
                    )
                except (OSError, UnicodeError, PageError):
                    continue
                comp_path = self.tmp_dir / f"companion-{self.sequence}-{idx}.vala"
                comp_path.write_text(comp_vala, encoding="utf-8")
                extra_args.append(str(comp_path))
                temp_files.append(comp_path)
                companion_map[path_to_uri(comp_path)] = {
                    "kind": "vr",
                    "uri": path_to_uri(dep),
                    "source": raw,
                    "generated": comp_vala,
                    "mappings": comp_mappings,
                }
            elif dep.suffix == ".vala":
                if open_documents and dep in open_documents:
                    comp_path = self.tmp_dir / f"companion-{self.sequence}-{idx}.vala"
                    comp_path.write_text(open_documents[dep], encoding="utf-8")
                    extra_args.append(str(comp_path))
                    temp_files.append(comp_path)
                    companion_map[path_to_uri(comp_path)] = {
                        "kind": "vala",
                        "uri": path_to_uri(dep),
                    }
                elif dep.is_file():
                    extra_args.append(str(dep))
        return extra_args, temp_files, companion_map

    def _project_for_vls(
        self,
        source: str,
        filename: str,
        offset: int,
        vala_opts: list[str],
        companion_sources: list[Path] | None = None,
        open_documents: dict[Path, str] | None = None,
    ) -> tuple[
        str, str, str, list[tuple[int, int, int]], tuple[int, int, int],
        int, dict[str, int], list[Path], dict[str, dict[str, Any]],
    ] | None:
        if not vala_opts or not self.ensure_started():
            return None
        generated, mappings = generate_page(source, filename, for_completion=True, build_browser=False)
        mapping = next(
            (m for m in mappings if m[0] <= offset <= m[0] + m[2]),
            None,
        )
        if mapping is None:
            return None
        self.sequence += 1
        assert self.tmp_dir is not None
        companion_args, temp_files, companion_map = self._prepare_companions(
            companion_sources, open_documents
        )
        all_opts = ["-D", "VR_TEST_BUILD", *vala_opts, *companion_args]
        quoted_opts = " ".join("'" + arg.replace("'", "'\\''") + "'" for arg in all_opts)
        preamble = f"// valac {quoted_opts}\n"
        projected = preamble + generated
        orig_start, gen_start, length = mapping
        seg_start = len(preamble) + gen_start
        proj_offset = seg_start + (offset - orig_start)
        p_starts = line_starts(projected)
        # VLS 0.48 uses Unicode code-point columns (not UTF-16).
        pos_utf16 = offset_to_position(projected, proj_offset)
        line_idx = pos_utf16["line"]
        codepoint_col = proj_offset - p_starts[line_idx]
        uri = path_to_uri(self.tmp_dir / f"page-{self.sequence}.vala")
        return (
            uri, projected, generated, mappings, mapping, seg_start,
            {"line": line_idx, "character": codepoint_col},
            temp_files, companion_map,
        )

    @staticmethod
    def _cleanup_temp_files(temp_files: list[Path]) -> None:
        for path in temp_files:
            try:
                path.unlink(missing_ok=True)
            except OSError:
                pass

    @staticmethod
    def _remap_vr_location(
        target_range: dict[str, Any],
        target_uri: str,
        vr_source: str,
        projected_text: str,
        mappings: list[tuple[int, int, int]],
        preamble_len: int = 0,
        *,
        fallback_to_component: bool = False,
    ) -> dict[str, Any] | None:
        starts = line_starts(projected_text)
        s_line = target_range["start"]["line"]
        s_col = target_range["start"]["character"]
        e_line = target_range["end"]["line"]
        e_col = target_range["end"]["character"]
        if s_line < 0 or e_line < 0 or s_line >= len(starts) or e_line >= len(starts):
            return None
        proj_start = starts[s_line] + s_col - preamble_len
        proj_end = starts[e_line] + e_col - preamble_len
        for orig_s, gen_s, seg_len in mappings:
            if gen_s <= proj_start <= gen_s + seg_len:
                os_ = orig_s + max(0, proj_start - gen_s)
                oe_ = orig_s + min(seg_len, max(0, proj_end - gen_s))
                return {"uri": target_uri, "range": make_range(vr_source, os_, max(oe_, os_ + 1))}
        if fallback_to_component:
            comp_match = re.search(r"^@component[ \t]+([A-Za-z_]\w*)", vr_source, re.M)
            if comp_match:
                return {"uri": target_uri, "range": make_range(vr_source, comp_match.start(1), comp_match.end(1))}
            return {"uri": target_uri, "range": make_range(vr_source, 0, min(1, len(vr_source)))}
        return None

    def _vls_point_to_orig_offset(
        self,
        projected: str,
        p_starts: list[int],
        point: dict[str, int],
        seg_start: int,
        orig_start: int,
    ) -> int:
        line = point.get("line", 0)
        col = point.get("character", 0)
        if line < 0 or line >= len(p_starts):
            return -1
        proj_offset = p_starts[line] + col
        return proj_offset - seg_start + orig_start

    def complete(
        self,
        source: str,
        filename: str,
        offset: int,
        vala_opts: list[str],
        *,
        snippet_support: bool,
        companion_sources: list[Path] | None = None,
        open_documents: dict[Path, str] | None = None,
    ) -> list[dict[str, Any]]:
        proj = self._project_for_vls(
            source, filename, offset, vala_opts,
            companion_sources=companion_sources,
            open_documents=open_documents,
        )
        if proj is None:
            return []
        uri, projected, _, _, (orig_start, _, length), seg_start, position, temp_files, _ = proj
        p_starts = line_starts(projected)
        self._send({
            "jsonrpc": "2.0",
            "method": "textDocument/didOpen",
            "params": {"textDocument": {"uri": uri, "languageId": "vala", "version": 1, "text": projected}},
        })
        try:
            result = self._request("textDocument/completion", {
                "textDocument": {"uri": uri},
                "position": position,
            })
        finally:
            self._send({
                "jsonrpc": "2.0",
                "method": "textDocument/didClose",
                "params": {"textDocument": {"uri": uri}},
            })
            self._cleanup_temp_files(temp_files)
        if not result:
            return []
        raw_items = result.get("items", []) if isinstance(result, dict) else result
        mapped_items: list[dict[str, Any]] = []
        for item in raw_items:
            if not isinstance(item, dict):
                continue
            if item.get("additionalTextEdits") or item.get("command"):
                continue
            out = dict(item)
            if not snippet_support and out.get("insertTextFormat") == 2:
                out["insertTextFormat"] = 1
                if "insertText" in out:
                    out["insertText"] = re.sub(r"\$\{\d+:?([^}]*)\}|\$\d+", r"\1", out["insertText"])
            edit = out.get("textEdit")
            if isinstance(edit, dict):
                rng = edit.get("range") or edit.get("replace")
                if not isinstance(rng, dict):
                    continue
                from_off = self._vls_point_to_orig_offset(projected, p_starts, rng["start"], seg_start, orig_start)
                to_off = self._vls_point_to_orig_offset(projected, p_starts, rng["end"], seg_start, orig_start)
                if from_off < orig_start or to_off > orig_start + length:
                    continue
                new_text = edit.get("newText", out.get("label", ""))
                if not snippet_support and out.get("insertTextFormat") == 2:
                    out["insertTextFormat"] = 1
                    new_text = re.sub(r"\$\{\d+:?([^}]*)\}|\$\d+", r"\1", new_text)
                out["textEdit"] = {"range": make_range(source, from_off, to_off), "newText": new_text}
            mapped_items.append(out)
        return mapped_items

    def definition(
        self,
        source: str,
        doc_uri: str,
        filename: str,
        offset: int,
        vala_opts: list[str],
        *,
        companion_sources: list[Path] | None = None,
        open_documents: dict[Path, str] | None = None,
    ) -> list[dict[str, Any]]:
        proj = self._project_for_vls(
            source, filename, offset, vala_opts,
            companion_sources=companion_sources,
            open_documents=open_documents,
        )
        if proj is None:
            return []
        uri, projected, generated, mappings, _, _, position, temp_files, companion_map = proj
        preamble_len = len(projected) - len(generated)
        self._send({
            "jsonrpc": "2.0",
            "method": "textDocument/didOpen",
            "params": {"textDocument": {"uri": uri, "languageId": "vala", "version": 1, "text": projected}},
        })
        try:
            result = self._request("textDocument/definition", {
                "textDocument": {"uri": uri},
                "position": position,
            })
        finally:
            self._send({
                "jsonrpc": "2.0",
                "method": "textDocument/didClose",
                "params": {"textDocument": {"uri": uri}},
            })
            self._cleanup_temp_files(temp_files)
        if not result:
            return []
        locations = result if isinstance(result, list) else [result]
        remapped: list[dict[str, Any]] = []
        for loc in locations:
            if not isinstance(loc, dict):
                continue
            target_uri = loc.get("uri") or loc.get("targetUri")
            target_range = loc.get("range") or loc.get("targetSelectionRange") or loc.get("targetRange")
            if not target_uri or not target_range:
                continue
            if target_uri == uri:
                mapped = self._remap_vr_location(
                    target_range, doc_uri, source, projected, mappings, preamble_len=preamble_len
                )
                if mapped:
                    remapped.append(mapped)
                continue
            companion = companion_map.get(target_uri)
            if companion is not None:
                if companion["kind"] == "vala":
                    remapped.append({"uri": companion["uri"], "range": target_range})
                else:
                    mapped = self._remap_vr_location(
                        target_range,
                        companion["uri"],
                        companion["source"],
                        companion["generated"],
                        companion["mappings"],
                        fallback_to_component=True,
                    )
                    if mapped:
                        remapped.append(mapped)
                continue
            remapped.append({"uri": target_uri, "range": target_range})
        return remapped

    def hover(
        self,
        source: str,
        filename: str,
        offset: int,
        vala_opts: list[str],
        *,
        companion_sources: list[Path] | None = None,
        open_documents: dict[Path, str] | None = None,
    ) -> dict[str, Any] | None:
        proj = self._project_for_vls(
            source, filename, offset, vala_opts,
            companion_sources=companion_sources,
            open_documents=open_documents,
        )
        if proj is None:
            return None
        uri, projected, _, _, _, _, position, temp_files, _ = proj
        self._send({
            "jsonrpc": "2.0",
            "method": "textDocument/didOpen",
            "params": {"textDocument": {"uri": uri, "languageId": "vala", "version": 1, "text": projected}},
        })
        try:
            result = self._request("textDocument/hover", {
                "textDocument": {"uri": uri},
                "position": position,
            })
        finally:
            self._send({
                "jsonrpc": "2.0",
                "method": "textDocument/didClose",
                "params": {"textDocument": {"uri": uri}},
            })
            self._cleanup_temp_files(temp_files)
        if isinstance(result, dict) and "contents" in result:
            return {"contents": result["contents"]}
        return None

    def dispose(self) -> None:
        if self.proc is not None:
            try:
                if self.proc.poll() is None:
                    self.proc.terminate()
                    try:
                        self.proc.wait(timeout=1)
                    except subprocess.TimeoutExpired:
                        self.proc.kill()
            except OSError:
                pass
            self.proc = None
        if self.tmp_dir is not None:
            shutil.rmtree(self.tmp_dir, ignore_errors=True)
            self.tmp_dir = None


class VrLspServer:
    def __init__(
        self,
        *,
        vls_cmd: list[str] | None = None,
        enable_vls: bool = True,
        enable_valac: bool = True,
        light_diagnostics: bool = False,
        extra_packages: list[str] | None = None,
        explicit_sources: list[str] | None = None,
        auto_project_sources: bool = True,
    ):
        self.documents: dict[str, str] = {}
        self.root_dir: Path | None = None
        self.snippet_support = False
        self.shutdown_requested = False
        self.enable_vls = enable_vls
        self.enable_valac = enable_valac
        self.light_diagnostics = light_diagnostics
        self.extra_packages = extra_packages or []
        self.explicit_sources = explicit_sources or []
        self.auto_project_sources = auto_project_sources
        self.vls = VlsBridge(vls_cmd or ["vala-language-server"]) if enable_vls else None
        self._vala_opts_cache: list[str] | None = None

    def vala_opts(self) -> list[str]:
        if self._vala_opts_cache is None:
            self._vala_opts_cache = discover_vala_options(self.root_dir, self.extra_packages)
        return self._vala_opts_cache

    def _open_doc_map(self) -> dict[Path, str]:
        mapped: dict[Path, str] = {}
        for doc_uri, text in self.documents.items():
            p = uri_to_path(doc_uri)
            if p is not None:
                mapped[p.resolve()] = text
        return mapped

    def _companions_for(self, path: Path | None) -> list[Path]:
        return discover_project_sources(
            self.root_dir, path, self.explicit_sources,
            auto_discover=self.auto_project_sources,
        )

    def _publish_diagnostics(self, uri: str, text: str, *, run_valac: bool) -> dict[str, Any]:
        path = uri_to_path(uri)
        filename = str(path) if path else "page.vr"
        companions = self._companions_for(path) if (run_valac and self.enable_valac) else []
        diags = compute_diagnostics(
            text, filename, self.vala_opts(),
            run_valac=run_valac and self.enable_valac,
            companion_sources=companions,
            open_documents=self._open_doc_map(),
        )
        return {
            "jsonrpc": "2.0",
            "method": "textDocument/publishDiagnostics",
            "params": {"uri": uri, "diagnostics": diags},
        }

    def handle_message(self, msg: dict[str, Any]) -> list[dict[str, Any]]:
        method = msg.get("method")
        req_id = msg.get("id")
        params = msg.get("params") or {}
        outgoing: list[dict[str, Any]] = []

        if method == "initialize":
            root_uri = params.get("rootUri")
            root_path = params.get("rootPath")
            self.root_dir = uri_to_path(root_uri) or (Path(root_path) if root_path else None)
            self._vala_opts_cache = None
            caps = params.get("capabilities") or {}
            comp_item = (
                caps.get("textDocument", {})
                .get("completion", {})
                .get("completionItem", {})
            )
            self.snippet_support = bool(comp_item.get("snippetSupport", False))
            outgoing.append({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "serverInfo": {"name": "valareborn-vr-lsp", "version": "1.10.0"},
                    "capabilities": {
                        "textDocumentSync": {
                            "openClose": True,
                            "change": 1,
                            "save": {"includeText": True},
                        },
                        "completionProvider": {
                            "resolveProvider": False,
                            "triggerCharacters": ["@", " ", "<", "/", ".", ">", "=", '"', "'", "{"],
                        },
                        "definitionProvider": True,
                        "hoverProvider": True,
                    },
                },
            })
            return outgoing

        if method == "initialized":
            return outgoing

        if method == "shutdown":
            self.shutdown_requested = True
            if self.vls:
                self.vls.dispose()
            outgoing.append({"jsonrpc": "2.0", "id": req_id, "result": None})
            return outgoing

        if method == "exit":
            if self.vls:
                self.vls.dispose()
            raise SystemExit(0 if self.shutdown_requested else 1)

        if method == "textDocument/didOpen":
            td = params.get("textDocument") or {}
            uri = td.get("uri", "")
            text = td.get("text", "").replace("\r\n", "\n").replace("\r", "\n")
            self.documents[uri] = text
            outgoing.append(self._publish_diagnostics(uri, text, run_valac=True))
            return outgoing

        if method == "textDocument/didChange":
            td = params.get("textDocument") or {}
            uri = td.get("uri", "")
            changes = params.get("contentChanges") or []
            if changes:
                text = changes[-1].get("text", "").replace("\r\n", "\n").replace("\r", "\n")
                self.documents[uri] = text
                outgoing.append(self._publish_diagnostics(uri, text, run_valac=not self.light_diagnostics))
            return outgoing

        if method == "textDocument/didSave":
            td = params.get("textDocument") or {}
            uri = td.get("uri", "")
            if "text" in params and params["text"] is not None:
                text = params["text"].replace("\r\n", "\n").replace("\r", "\n")
                self.documents[uri] = text
            elif uri in self.documents:
                text = self.documents[uri]
            else:
                path = uri_to_path(uri)
                text = path.read_text(encoding="utf-8").replace("\r\n", "\n") if path and path.is_file() else ""
                self.documents[uri] = text
            outgoing.append(self._publish_diagnostics(uri, text, run_valac=True))
            return outgoing

        if method == "textDocument/didClose":
            td = params.get("textDocument") or {}
            uri = td.get("uri", "")
            self.documents.pop(uri, None)
            outgoing.append({
                "jsonrpc": "2.0",
                "method": "textDocument/publishDiagnostics",
                "params": {"uri": uri, "diagnostics": []},
            })
            return outgoing

        if method == "textDocument/completion":
            items = self._complete(params)
            outgoing.append({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"isIncomplete": True, "items": items},
            })
            return outgoing

        if method == "textDocument/definition":
            locs = self._definition(params)
            outgoing.append({"jsonrpc": "2.0", "id": req_id, "result": locs})
            return outgoing

        if method == "textDocument/hover":
            hover = self._hover(params)
            outgoing.append({"jsonrpc": "2.0", "id": req_id, "result": hover})
            return outgoing

        if req_id is not None:
            outgoing.append({
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32601, "message": f"Méthode non prise en charge : {method}"},
            })
        return outgoing

    def _complete(self, params: dict[str, Any]) -> list[dict[str, Any]]:
        td = params.get("textDocument") or {}
        uri = td.get("uri", "")
        source = self.documents.get(uri)
        if source is None:
            return []
        pos = params.get("position") or {}
        offset = position_to_offset(source, int(pos.get("line", 0)), int(pos.get("character", 0)))
        ctx = analyze_context(source, offset, snippet_support=self.snippet_support)
        if ctx["kind"] in ("directive", "html"):
            return ctx["items"]
        if ctx["kind"] == "vala":
            comp_ctx = params.get("context") or {}
            trigger = comp_ctx.get("triggerCharacter")
            if not ctx.get("in_attribute") and trigger and trigger != ".":
                return []
            if not ctx.get("in_attribute") and in_vala_literal(ctx["vala_prefix"]):
                return []
            if self.vls is None:
                return []
            path = uri_to_path(uri)
            filename = str(path) if path else "page.vr"
            return self.vls.complete(
                source, filename, offset, self.vala_opts(),
                snippet_support=self.snippet_support,
                companion_sources=self._companions_for(path),
                open_documents=self._open_doc_map(),
            )
        return []

    def _definition(self, params: dict[str, Any]) -> list[dict[str, Any]]:
        if self.vls is None:
            return []
        td = params.get("textDocument") or {}
        uri = td.get("uri", "")
        source = self.documents.get(uri)
        if source is None:
            return []
        pos = params.get("position") or {}
        offset = position_to_offset(source, int(pos.get("line", 0)), int(pos.get("character", 0)))
        ctx = analyze_context(source, offset, snippet_support=False)
        if ctx["kind"] != "vala":
            return []
        path = uri_to_path(uri)
        filename = str(path) if path else "page.vr"
        return self.vls.definition(
            source, uri, filename, offset, self.vala_opts(),
            companion_sources=self._companions_for(path),
            open_documents=self._open_doc_map(),
        )

    def _hover(self, params: dict[str, Any]) -> dict[str, Any] | None:
        td = params.get("textDocument") or {}
        uri = td.get("uri", "")
        source = self.documents.get(uri)
        if source is None:
            return None
        pos = params.get("position") or {}
        offset = position_to_offset(source, int(pos.get("line", 0)), int(pos.get("character", 0)))
        # Check directive/attribute token under cursor first.
        start = offset
        while start > 0 and re.match(r"[@a-zA-Z0-9_:-]", source[start - 1]):
            start -= 1
        end = offset
        while end < len(source) and re.match(r"[@a-zA-Z0-9_:-]", source[end]):
            end += 1
        token = source[start:end]
        if token in DIRECTIVE_DOCS:
            return {"contents": {"kind": "markdown", "value": f"**`{token}`**\n\n{DIRECTIVE_DOCS[token]}"}}
        for attrs in list(VR_TAG_ATTRS.values()) + [VR_GLOBAL_ATTRS]:
            for attr_name, doc in attrs:
                if token == attr_name:
                    return {"contents": {"kind": "markdown", "value": f"**`{attr_name}`**\n\n{doc}"}}
        ctx = analyze_context(source, offset, snippet_support=False)
        if ctx["kind"] == "vala" and self.vls is not None:
            path = uri_to_path(uri)
            filename = str(path) if path else "page.vr"
            return self.vls.hover(
                source, filename, offset, self.vala_opts(),
                companion_sources=self._companions_for(path),
                open_documents=self._open_doc_map(),
            )
        return None


def read_lsp_message(stream) -> dict[str, Any] | None:
    headers: dict[str, str] = {}
    while True:
        line = stream.readline()
        if not line:
            return None
        if line in (b"\r\n", b"\n"):
            break
        decoded = line.decode("ascii", errors="replace").strip()
        if ":" in decoded:
            k, v = decoded.split(":", 1)
            headers[k.strip().lower()] = v.strip()
    length = int(headers.get("content-length", "0"))
    if length <= 0:
        return None
    body = stream.read(length)
    if len(body) < length:
        return None
    return json.loads(body.decode("utf-8"))


def write_lsp_message(stream, message: dict[str, Any]) -> None:
    raw = json.dumps(message, separators=(",", ":")).encode("utf-8")
    stream.write(f"Content-Length: {len(raw)}\r\n\r\n".encode("ascii") + raw)
    stream.flush()


def main() -> int:
    parser = argparse.ArgumentParser(description="Serveur LSP léger ValaReborn pour les pages .vr")
    parser.add_argument("--vls-cmd", default=os.environ.get("VR_LSP_VLS_CMD", "vala-language-server"),
                        help="commande vala-language-server à utiliser")
    parser.add_argument("--no-vls", action="store_true",
                        help="désactiver la projection vers vala-language-server (directives, HTML et valac uniquement)")
    parser.add_argument("--no-valac", action="store_true",
                        help="désactiver les diagnostics valac (pages.py uniquement)")
    parser.add_argument("--light-diagnostics", action="store_true",
                        help="n’exécuter valac qu’à l’ouverture et à la sauvegarde (pages.py au fil de la saisie)")
    parser.add_argument("--pkg", action="append", default=[],
                        help="paquet Vala supplémentaire à inclure (répétable)")
    parser.add_argument("--source", action="append", default=[],
                        help="fichier compagnon (.vala ou .vr) relatif à la racine du projet (répétable)")
    parser.add_argument("--no-project-sources", action="store_true",
                        help="ne pas découvrir automatiquement les fichiers compagnons du projet")
    args = parser.parse_args()

    server = VrLspServer(
        vls_cmd=[args.vls_cmd],
        enable_vls=not args.no_vls,
        enable_valac=not args.no_valac,
        light_diagnostics=args.light_diagnostics,
        extra_packages=args.pkg,
        explicit_sources=args.source,
        auto_project_sources=not args.no_project_sources,
    )
    stdin = sys.stdin.buffer
    stdout = sys.stdout.buffer
    try:
        while True:
            msg = read_lsp_message(stdin)
            if msg is None:
                break
            for response in server.handle_message(msg):
                write_lsp_message(stdout, response)
    finally:
        if server.vls:
            server.vls.dispose()
    return 0


if __name__ == "__main__":
    sys.exit(main())
