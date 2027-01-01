"""Compile declarative HTML and Vala into native components and browser modules."""

import base64
import html
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from typing import NamedTuple, Optional


MODES = {
    "Static": "STATIC",
    "InteractiveServer": "INTERACTIVE_SERVER",
    "InteractiveWebAssembly": "INTERACTIVE_WEBASSEMBLY",
    "InteractiveAuto": "INTERACTIVE_AUTO",
}
VALUE_DIRECTIVES = ("component", "page", "title", "rendermode", "prerender", "state")
DIRECTIVES = (*VALUE_DIRECTIVES, "factory")
PRERENDER_VALUES = ("true", "false")
DIRECTIVE = re.compile(r"@(?:(?P<name>" + "|".join(VALUE_DIRECTIVES)
                       + r")[ \t]+(?P<value>.+)|(?P<flag>factory)[ \t]*)")
CODE_MARKER = r"^@code[ \t]*\{[ \t]*(?=\n|$)"
IDENTIFIER = r"[a-zA-Z_][a-zA-Z_0-9]*"
LOOP_LINE = r"^[ \t]*@(?:if|else|endif|foreach|endforeach)\b[^\n]*"
IF_START = re.compile(r"[ \t]*@if[ \t]+(.+?)[ \t]*")
ELSE_LINE = re.compile(r"[ \t]*@else[ \t]*")
ENDIF_LINE = re.compile(r"[ \t]*@endif[ \t]*")
LOOP_START = re.compile(rf"[ \t]*@foreach[ \t]+({IDENTIFIER})[ \t]+in[ \t]+(.+?)[ \t]*")
LOOP_END = re.compile(r"[ \t]*@endforeach[ \t]*")
PARTIAL_LOOP = re.compile(rf"[ \t]*@foreach[ \t]+({IDENTIFIER})(?:[ \t]+[^\n]*)?")
# Shared with the editor's HTML projection. Stop recovery at the next
# interpolation or HTML tag so one incomplete expression does not hide others.
INTERPOLATION = (
    r'\{\{(?:(?:"""(?:(?!""")[\s\S])*"""|"(?!\"\")(?:\\.|[^"\\\n])*"|'
    r"'(?:\\.|[^'\\\n])*'|/\*[\s\S]*?\*/|//[^\n]*\n|"
    r'''(?!\{\{|\}\}|</[a-zA-Z]|["']|/[/*])[\s\S])*?(\}\})|(?:(?!\{\{|</[a-zA-Z])[^\n])*)'''
)
EVENT_TAGS = {"@onclick": "button", "@onsubmit": "form"}
BIND_ATTRS = {"@bind": "change", "@bind:input": "input"}
BIND_TAGS = {"input", "textarea", "select"}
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


class Binding(NamedTuple):
    start: int
    end: int
    handler: str
    handler_start: int
    has_payload: bool
    kind: str = "event"
    after: Optional[str] = None
    after_start: Optional[int] = None


class TemplatePart(NamedTuple):
    kind: str
    text: str
    offset: Optional[int] = None
    extra: Optional[str] = None


def split_page(source, *, for_completion=False):
    directives = {}
    values = {}
    offset = 0
    for line in source.splitlines(keepends=True):
        if not line.startswith("@"):
            break
        directive = line.rstrip("\r\n")
        match = DIRECTIVE.fullmatch(directive)
        if re.fullmatch(CODE_MARKER, directive) or re.fullmatch(LOOP_LINE, directive):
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


def mask_interpolations(markup, interpolations):
    masked = []
    offset = 0
    for match in interpolations:
        masked.extend((markup[offset:match.start()], "x" * len(match[0])))
        offset = match.end()
    masked.append(markup[offset:])
    return "".join(masked)


def html_tokens(html):
    offset = 0
    while token := HTML_TOKEN.search(html, offset):
        offset = token.end()
        tag = token[1].lower() if token[1] else None
        if tag == "plaintext":
            offset = len(html)
        if tag in RAW_TEXT:
            closing = re.compile(rf"</{tag}(?=[\s/>])[^>]*>", re.I)
            match = closing.search(html, offset)
            offset = match.end() if match else len(html)
        yield token, tag, offset


def attr_quoted_value(markup, attr):
    quoted = 2 if attr[2] is not None else 3
    start, end = attr.span(quoted)
    return markup[start:end], start, end


def event_bindings(markup, markup_start, html, tokens, state_field, *, for_completion, int_fields):
    bindings = []
    replacements = []
    manual = None
    for token, tag, raw_end in tokens:
        if tag is None:
            continue
        attrs = list(ATTRIBUTE.finditer(html, *token.span("attrs")))
        events = [attr for attr in attrs if attr[1].lower() in EVENT_TAGS]
        binds = [attr for attr in attrs if attr[1].lower() in BIND_ATTRS]
        afters = [attr for attr in attrs if attr[1].lower() == "@bind:after"]
        payload = next((attr for attr in attrs if attr[1].lower() == "data-vr-payload"), None)
        fetch = next((attr for attr in attrs if attr[1].lower() == "data-vr-fetch"), None)
        if tag in (*EVENT_TAGS.values(), *BIND_TAGS) and manual is None:
            manual = next((attr for attr in attrs if attr[1].lower() in ("data-vr-event", "data-vr-bind")), None)
        for attr in events:
            event = attr[1].lower()
            handler, start, _ = attr_quoted_value(markup, attr)
            message = None
            if tag != EVENT_TAGS[event]:
                message = f"{event} s’utilise sur <{EVENT_TAGS[event]}>"
            elif len(events) > 1:
                message = f"{event} est dupliqué"
            elif not re.fullmatch(IDENTIFIER, handler):
                message = f'{event} attend un nom de méthode entre guillemets'
            elif fetch is not None and (event != "@onclick" or payload is not None):
                message = "data-vr-fetch exige @onclick et remplace data-vr-payload"
            elif event == "@onclick" and (payload is not None or fetch is not None) and not state_field:
                message = "@onclick appelle une méthode sans argument"
            if message:
                if for_completion:
                    continue
                raise PageError(message, markup_start + attr.start(), markup_start + attr.end())
            event_id = len(bindings) + 1
            bindings.append(Binding(attr.start(), attr.end(), handler, markup_start + start,
                                    event == "@onsubmit" or payload is not None or fetch is not None))
            replacements.append((attr.start(), attr.end(), [TemplatePart("literal", f'data-vr-event="{event_id}"')]))

        if afters and not binds:
            if not for_completion:
                raise PageError("@bind:after exige @bind ou @bind:input",
                                markup_start + afters[0].start(), markup_start + afters[0].end())
            continue

        for bind_attr in binds:
            trigger = BIND_ATTRS[bind_attr[1].lower()]
            field, field_start, _ = attr_quoted_value(markup, bind_attr)
            message = None
            err_span = (bind_attr.start(), bind_attr.end())
            if tag not in BIND_TAGS:
                message = f"{bind_attr[1]} s’utilise sur <input>, <textarea> ou <select>"
            elif len(binds) > 1:
                message = "@bind est dupliqué sur cet élément"
            elif len(afters) > 1:
                message = "@bind:after est dupliqué sur cet élément"
                err_span = (afters[1].start(), afters[1].end())
            elif not re.fullmatch(IDENTIFIER, field):
                message = f"{bind_attr[1]} attend un nom de champ entre guillemets"
            elif state_field and field == state_field:
                message = f"@bind ne peut pas lier directement la collection @state {state_field}"
            after_name = None
            after_offset = None
            if message is None and afters:
                after_name, a_start, _ = attr_quoted_value(markup, afters[0])
                if not re.fullmatch(IDENTIFIER, after_name):
                    message = "@bind:after attend un nom de méthode entre guillemets"
                    err_span = (afters[0].start(), afters[0].end())
                else:
                    after_offset = markup_start + a_start

            attr_names = {attr[1].lower(): attr for attr in attrs}
            is_checkbox = False
            if tag == "input" and "type" in attr_names:
                type_attr = attr_names["type"]
                raw_type = (type_attr[2] if type_attr[2] is not None
                            else type_attr[3] if type_attr[3] is not None
                            else type_attr[0].split("=", 1)[1] if "=" in type_attr[0] else "")
                is_checkbox = raw_type.strip().lower() == "checkbox"

            if message is None:
                if tag == "input" and is_checkbox and "checked" in attr_names:
                    conflict = attr_names["checked"]
                    message = "@bind gère déjà l’attribut checked"
                    err_span = (conflict.start(), conflict.end())
                elif tag == "input" and not is_checkbox and "value" in attr_names:
                    conflict = attr_names["value"]
                    message = "@bind gère déjà l’attribut value"
                    err_span = (conflict.start(), conflict.end())
                elif tag == "select" and "data-vr-value" in attr_names:
                    conflict = attr_names["data-vr-value"]
                    message = "@bind gère déjà la valeur sélectionnée"
                    err_span = (conflict.start(), conflict.end())
                elif tag == "textarea":
                    inner = markup[token.end():raw_end]
                    closing = re.search(r"</textarea(?=[\s/>])[^>]*>\Z", inner, re.I)
                    body = inner[:closing.start()] if closing else inner
                    if body.strip():
                        message = "un <textarea> avec @bind doit être vide"
                        err_span = (bind_attr.start(), bind_attr.end())

            if message:
                if for_completion:
                    continue
                raise PageError(message, markup_start + err_span[0], markup_start + err_span[1])

            event_id = len(bindings) + 1
            kind = "bind_checkbox" if is_checkbox else "bind_text"
            if tag == "input" and not is_checkbox and field in int_fields:
                kind = "bind_int"
            field_offset = markup_start + field_start
            bindings.append(Binding(bind_attr.start(), bind_attr.end(), field, field_offset, True,
                                    kind=kind, after=after_name, after_start=after_offset))
            focus_attr = "" if "data-vr-focus" in attr_names else f' data-vr-focus="vr-bind-{field}"'
            wire_attrs = f'data-vr-event="{event_id}" data-vr-bind="{trigger}"{focus_attr}'
            if tag == "input" and is_checkbox:
                replacements.append((bind_attr.start(), bind_attr.end(), [
                    TemplatePart("literal", wire_attrs),
                    TemplatePart("bind_checked", field, field_offset),
                ]))
            elif tag == "input":
                replacements.append((bind_attr.start(), bind_attr.end(), [
                    TemplatePart("literal", 'value="'),
                    TemplatePart("bind_int" if kind == "bind_int" else "bind_value", field, field_offset),
                    TemplatePart("literal", f'" {wire_attrs}'),
                ]))
            elif tag == "select":
                replacements.append((bind_attr.start(), bind_attr.end(), [
                    TemplatePart("literal", 'data-vr-value="'),
                    TemplatePart("bind_value", field, field_offset),
                    TemplatePart("literal", f'" {wire_attrs}'),
                ]))
            else:  # textarea
                replacements.append((bind_attr.start(), bind_attr.end(), [
                    TemplatePart("literal", wire_attrs),
                ]))
                replacements.append((token.end(), token.end(), [
                    TemplatePart("bind_value", field, field_offset),
                ]))
            if afters:
                replacements.append((afters[0].start(), afters[0].end(), []))
            break

    if bindings and manual is not None and not for_completion:
        raise PageError("utilisez les liaisons déclaratives ou data-vr-event dans cette page",
                        markup_start + manual.start(), markup_start + manual.end())
    return bindings, replacements


def control_parts(markup, markup_start, html, tokens, state_field, *, for_completion):
    stack = []
    token_index = 0
    for line in re.finditer(LOOP_LINE, html, re.M):
        start, end = line.span()
        while token_index < len(tokens) and tokens[token_index][2] <= start:
            token_index += 1
        if token_index < len(tokens) and tokens[token_index][0].start() <= start:
            continue
        offset = markup_start + start
        raw_line = markup[start:end]
        message = None
        if match := IF_START.fullmatch(raw_line):
            condition = match[1].strip()
            cond_offset = markup_start + start + match.start(1)
            stack.append(["if", offset, markup_start + end, False])
            yield start, end, [TemplatePart("if", condition, cond_offset)]
            continue
        if ELSE_LINE.fullmatch(raw_line):
            if stack and stack[-1][0] == "if" and not stack[-1][3]:
                stack[-1][3] = True
                yield start, end, [TemplatePart("else", "} else {")]
                continue
            message = "@else sans @if correspondant"
        elif ENDIF_LINE.fullmatch(raw_line):
            if stack and stack[-1][0] == "if":
                stack.pop()
                yield start, end, [TemplatePart("endblock", "}")]
                continue
            message = "@endif sans @if"
        elif match := LOOP_START.fullmatch(raw_line):
            item = match[1]
            collection = match[2].strip()
            coll_offset = markup_start + start + match.start(2)
            if state_field:
                if not for_completion and collection != state_field:
                    message = "@foreach attend la collection déclarée avec @state"
                else:
                    stack.append(["foreach", offset, markup_start + end, False])
                    yield start, end, [TemplatePart("loop", f"foreach (var {item} in this.{state_field}) {{", extra=item)]
                    continue
            else:
                stack.append(["foreach", offset, markup_start + end, False])
                yield start, end, [TemplatePart("loop_expr", collection, coll_offset, item)]
                continue
        elif for_completion and (partial := PARTIAL_LOOP.fullmatch(raw_line)):
            item = partial[1]
            if state_field:
                stack.append(["foreach", offset, markup_start + end, False])
                yield start, end, [TemplatePart("loop", f"foreach (var {item} in this.{state_field}) {{", extra=item)]
            continue
        elif LOOP_END.fullmatch(raw_line):
            if stack and stack[-1][0] == "foreach":
                stack.pop()
                yield start, end, [TemplatePart("endblock", "}")]
                continue
            message = "@endforeach sans @foreach"
        else:
            if raw_line.lstrip().startswith("@if"):
                message = "utilisez @if condition sur sa propre ligne"
            else:
                message = "utilisez @foreach élément in collection et @endforeach sur leurs propres lignes"
        if message and not for_completion:
            raise PageError(message, offset, markup_start + end)
    if stack and not for_completion:
        kind, err_start, err_end, _ = stack[-1]
        if kind == "if":
            raise PageError("@if non fermé : ajoutez @endif", err_start, err_end)
        raise PageError("@foreach non fermé : ajoutez @endforeach", err_start, err_end)
    for _ in stack:
        yield len(markup), len(markup), [TemplatePart("endblock", "}")]


def template_parts(markup, markup_start, state_field, *, for_completion, int_fields=()):
    interpolations = list(re.finditer(INTERPOLATION, markup))
    replacements = []
    for match in interpolations:
        offset = markup_start + match.start()
        text = markup[match.start() + 2:match.end() - (2 if match[1] else 0)]
        if not for_completion:
            if not match[1]:
                raise PageError("expression {{ … }} non fermée", offset, offset + 2)
            if not text.strip():
                raise PageError("expression {{ … }} vide", offset, offset + len(match[0]))
        if text or for_completion:
            expression_start = offset + 2
            if not for_completion:
                expression_start += len(text) - len(text.lstrip())
                text = text.strip()
            replacements.append((*match.span(), [TemplatePart("expression", text, expression_start)]))
    html = mask_interpolations(markup, interpolations)
    tokens = list(html_tokens(html))
    bindings, binding_replacements = event_bindings(
        markup, markup_start, html, tokens, state_field, for_completion=for_completion, int_fields=int_fields
    )
    replacements.extend(binding_replacements)
    replacements.extend(control_parts(markup, markup_start, html, tokens, state_field, for_completion=for_completion))
    parts = []
    offset = 0
    for start, end, part_list in sorted(replacements, key=lambda replacement: replacement[:2]):
        if start > offset:
            parts.append(TemplatePart("literal", markup[offset:start]))
        parts.extend(part_list)
        offset = end
    if offset < len(markup):
        parts.append(TemplatePart("literal", markup[offset:]))
    return parts, bindings


SAFE_STRING_LITERAL = r'"([^"\\\x00-\x1f\x7f-\x9f]*)"'


def _scalar_int_operand(expr, fields, state_field):
    if state_field:
        if re.fullmatch(rf"(?:this\s*\.\s*)?{re.escape(state_field)}\s*\.\s*length", expr):
            return f"this.{state_field}.length"
    field_match = re.fullmatch(rf"(?:this\s*\.\s*)?({IDENTIFIER})", expr)
    if field_match and fields.get(field_match[1]) == "int":
        return f"this.{field_match[1]}"
    return None


def _scalar_int_literal(expr):
    if not re.fullmatch(r"-?[0-9]+", expr):
        return None
    value = int(expr)
    if value < -2147483648 or value > 2147483647:
        return None
    return "int.MIN" if value == -2147483648 else str(value)


def _split_logical_terms(text, offset):
    """Split a flat @if condition on top-level && or || without crossing string literals or parentheses."""
    in_quotes = False
    paren_depth = 0
    found_ops = set()
    terms = []
    start = 0
    i = 0
    length = len(text)
    while i < length:
        ch = text[i]
        if in_quotes:
            if ch == "\\" and i + 1 < length:
                i += 2
                continue
            if ch == '"':
                in_quotes = False
            i += 1
            continue
        if ch == '"':
            in_quotes = True
            i += 1
            continue
        if ch == "(":
            paren_depth += 1
            if paren_depth > 64:
                raise PageError("trop de parenthèses imbriquées dans @if", offset, offset + length)
            i += 1
            continue
        if ch == ")":
            paren_depth -= 1
            if paren_depth < 0:
                raise PageError("parenthèse inattendue dans @if", offset + i, offset + i + 1)
            i += 1
            continue
        if paren_depth == 0 and i + 1 < length and text[i:i + 2] in ("&&", "||"):
            op = text[i:i + 2]
            found_ops.add(op)
            terms.append(text[start:i].strip())
            i += 2
            start = i
            continue
        i += 1
    if paren_depth:
        raise PageError("parenthèse non fermée dans @if", offset, offset + length)
    if len(found_ops) > 1:
        raise PageError(
            "en WebAssembly automatique, ne mélangez pas && et || sans parenthèses dans @if",
            offset, offset + len(text),
        )
    if not found_ops:
        return None, [text.strip()]
    terms.append(text[start:].strip())
    op = next(iter(found_ops))
    if any(not term for term in terms):
        raise PageError(
            f"en WebAssembly automatique, chaque opérande autour de {op} dans @if doit être une condition valide",
            offset, offset + len(text),
        )
    return op, terms


def _scalar_atomic_condition(text, fields, offset, *, state_field=None, loop_vars=(), method_names=None):
    match = re.fullmatch(rf"(?:(!)\s*)?(?:this\s*\.\s*)?({IDENTIFIER})", text)
    if match and fields.get(match[2]) == "bool":
        negated = "!" if match[1] else ""
        return f"{negated}this.{match[2]}"
    cmp_str = re.fullmatch(rf"(?:this\s*\.\s*)?({IDENTIFIER})\s*([=!]=)\s*{SAFE_STRING_LITERAL}", text)
    if cmp_str and fields.get(cmp_str[1]) == "string":
        return f"this.{cmp_str[1]} {cmp_str[2]} {vala_string(cmp_str[3])}"
    cmp_str_rev = re.fullmatch(rf"{SAFE_STRING_LITERAL}\s*([=!]=)\s*(?:this\s*\.\s*)?({IDENTIFIER})", text)
    if cmp_str_rev and fields.get(cmp_str_rev[3]) == "string":
        return f"{vala_string(cmp_str_rev[1])} {cmp_str_rev[2]} this.{cmp_str_rev[3]}"
    cmp_int = re.fullmatch(r"(.+?)\s*(==|!=|<=|>=|<|>)\s*(.+)", text)
    if cmp_int:
        left_raw, op, right_raw = cmp_int[1].strip(), cmp_int[2], cmp_int[3].strip()
        left_operand = _scalar_int_operand(left_raw, fields, state_field)
        right_operand = _scalar_int_operand(right_raw, fields, state_field)
        left_expr = left_operand if left_operand is not None else _scalar_int_literal(left_raw)
        right_expr = right_operand if right_operand is not None else _scalar_int_literal(right_raw)
        if (left_operand is not None or right_operand is not None) and left_expr is not None and right_expr is not None:
            return f"{left_expr} {op} {right_expr}"
    if method_names:
        call = re.fullmatch(rf"(?:(!)\s*)?(?:this\s*\.\s*)?({IDENTIFIER})\s*\(([^()]*)\)", text)
        if call and call[2] in method_names:
            negated = "!" if call[1] else ""
            raw_args = call[3].strip()
            formatted_args = []
            valid_args = True
            if raw_args:
                for arg in raw_args.split(","):
                    arg = arg.strip()
                    item_prop = re.fullmatch(rf"({IDENTIFIER})\s*\.\s*(id|text)", arg)
                    if item_prop and item_prop[1] in loop_vars:
                        formatted_args.append(f"{item_prop[1]}.{item_prop[2]}")
                    elif re.fullmatch(IDENTIFIER, arg) and arg in loop_vars:
                        formatted_args.append(arg)
                    elif (f_match := re.fullmatch(rf"(?:this\s*\.\s*)?({IDENTIFIER})", arg)) and f_match[1] in fields:
                        formatted_args.append(f"this.{f_match[1]}")
                    else:
                        valid_args = False
                        break
            if valid_args:
                return f"{negated}this.{call[2]} ({', '.join(formatted_args)})"
    raise PageError('en WebAssembly automatique, @if attend un champ booléen (@if champ / @if !champ), '
                    'une comparaison entière (@if a < b / @if collection.length == 0), '
                    'une comparaison de texte (@if champ == "valeur" / @if champ != ""), '
                    'ou une combinaison logique avec && ou ||',
                    offset, offset + len(text))


def scalar_condition(text, fields, offset, *, state_field=None, loop_vars=(), method_names=None):
    def group(expression, start):
        logical_op, terms = _split_logical_terms(expression, start)
        compiled = []
        cursor = 0
        for term in terms:
            pos = expression.index(term, cursor)
            cursor = pos + len(term)
            if term.startswith("(") and term.endswith(")"):
                compiled.append("(" + group(term[1:-1], start + pos + 1) + ")")
            else:
                compiled.append(_scalar_atomic_condition(
                    term, fields, start + pos, state_field=state_field,
                    loop_vars=loop_vars, method_names=method_names,
                ))
        return compiled[0] if logical_op is None else f" {logical_op} ".join(compiled)
    return f"if ({group(text, offset)}) {{"


def scalar_expression(text, fields, offset, *, state_field=None, loop_vars=()):
    if loop_vars:
        item_prop = re.fullmatch(rf"({IDENTIFIER})\s*\.\s*(text|id)", text)
        if item_prop and item_prop[1] in loop_vars:
            return f"vr_escape ({item_prop[1]}.{item_prop[2]})"

    if state_field:
        len_expr = re.fullmatch(
            rf"(?:this\s*\.\s*)?{re.escape(state_field)}\s*\.\s*length\s*\.\s*to_string\s*\(\s*\)", text
        )
        if len_expr:
            return f"vr_decimal (this.{state_field}.length)"

    plain = re.fullmatch(rf"(?:this\s*\.\s*)?({IDENTIFIER})", text)
    if plain and fields.get(plain[1]) == "string":
        return f"vr_escape (this.{plain[1]})"

    field = re.fullmatch(rf"(?:this\s*\.\s*)?({IDENTIFIER})\s*\.\s*to_string\s*\(\s*\)", text)
    if field and field[1] in fields and fields[field[1]] in ("int", "bool"):
        name = field[1]
        if fields[name] == "int":
            return f"vr_decimal (this.{name})"
        return f'(this.{name} ? "true" : "false")'

    # Only plain literals: Vala escape sequences would require a Vala lexer.
    literal = r'"([^"\\\x00-\x1f\x7f-\x9f]*)"'
    label = re.fullmatch(rf'(?:this\s*\.\s*)?({IDENTIFIER})\s*\?\s*{literal}\s*:\s*{literal}', text)
    if label and fields.get(label[1]) == "bool":
        # Match GLib.Markup.escape_text in the native renderer.
        yes, no = (vala_string(html.escape(s).replace("&#x27;", "&apos;")) for s in label.group(2, 3))
        return f"(this.{label[1]} ? {yes} : {no})"
    raise PageError("le WebAssembly automatique attend une interpolation de type "
                    '{{ texte }} (string), {{ champ.to_string () }} (int ou bool) ou {{ booléen ? "oui" : "non" }}',
                    offset, offset + len(text))


def render_statements(parts, escape, scalar_fields=None, *, state_field=None, method_names=None):
    block_kinds = ("loop", "loop_expr", "if", "else", "endblock")
    has_block = any(part.kind in block_kinds for part in parts)
    if has_block:
        yield '        string vr_html = "";\n', None, "", ""
    else:
        yield '        return ""', None, "", ""
    indent = "        "
    block_stack = []
    for kind, text, offset, extra in parts:
        if kind == "endblock":
            indent = indent[:-4]
            if block_stack:
                block_stack.pop()
            yield indent + "}\n", None, "", ""
            continue
        if kind == "else":
            indent = indent[:-4]
            yield indent + "} else {\n", None, "", ""
            indent += "    "
            continue
        if kind == "loop":
            block_stack.append(("loop", extra))
            yield indent + text + "\n", None, "", ""
            indent += "    "
            continue
        if kind == "loop_expr":
            if scalar_fields is not None:
                raise PageError("@foreach en WebAssembly automatique exige @state",
                                offset, offset + len(text))
            block_stack.append(("loop_expr", extra))
            yield indent + f"foreach (var {extra} in ", offset, text, ") {\n"
            indent += "    "
            continue
        if kind == "if":
            loop_vars = tuple(var for bkind, var in block_stack if bkind == "loop" and var)
            block_stack.append(("if", None))
            if scalar_fields is not None:
                yield indent + scalar_condition(
                    text, scalar_fields, offset,
                    state_field=state_field, loop_vars=loop_vars, method_names=method_names
                ) + "\n", offset, "", ""
            else:
                yield indent + "if ((", offset, text, ")) {\n"
            indent += "    "
            continue
        prefix = indent + "vr_html += " if has_block else " +\n            "
        suffix = ";\n" if has_block else ""
        if kind == "literal":
            yield prefix + vala_string(text) + suffix, None, "", ""
        elif kind == "bind_int":
            if scalar_fields is None:
                yield prefix + "this.", offset, text, ".to_string ()" + suffix
            else:
                yield prefix + "vr_decimal (this.", offset, text, ")" + suffix
        elif kind == "bind_value":
            yield prefix + f"{escape} (this.", offset, text, ")" + suffix
        elif kind == "bind_checked":
            yield prefix + "(this.", offset, text, ' ? " checked" : "")' + suffix
        elif scalar_fields is not None:
            loop_vars = tuple(var for bkind, var in block_stack if bkind == "loop" and var)
            expression = scalar_expression(
                text, scalar_fields, offset, state_field=state_field, loop_vars=loop_vars
            )
            yield prefix + expression + suffix, offset, "", ""
        else:
            yield prefix + f"{escape} ((", offset, text, "))" + suffix
    yield "        return vr_html;\n" if has_block else ";\n", None, "", ""


def dispatch_cases(bindings, *, list_state):
    for event_id, binding in enumerate(bindings, 1):
        prefix = f"        case {event_id}:\n"
        if binding.kind == "bind_checkbox":
            prefix += '            if (payload != "0" && payload != "1")\n                return false;\n'
            prefix += "            this."
            suffix = ' = payload == "1";\n'
            if binding.after:
                yield prefix, binding.handler_start, binding.handler, suffix
                yield "            this.", binding.after_start, binding.after, " ();\n            return true;\n"
            else:
                yield prefix, binding.handler_start, binding.handler, suffix + "            return true;\n"
            continue
        if binding.kind in ("bind_text", "bind_int"):
            value = "payload"
            if binding.kind == "bind_int":
                value = f"vr_value_{event_id}"
                cursor = f"vr_cursor_{event_id}"
                prefix += f"""            unowned string {cursor} = payload;
            int {value};
            if (!vr_parse_int (ref {cursor}, out {value}) || {cursor} != "")
                return false;
"""
            prefix += "            this."
            suffix = f" = {value};\n"
            if binding.after:
                yield prefix, binding.handler_start, binding.handler, suffix
                yield "            this.", binding.after_start, binding.after, " ();\n            return true;\n"
            else:
                yield prefix, binding.handler_start, binding.handler, suffix + "            return true;\n"
            continue
        if not binding.has_payload:
            prefix += '            if (payload != "")\n                return false;\n'
        return_result = list_state and binding.has_payload
        prefix += "            return this." if return_result else "            this."
        argument = "payload" if binding.has_payload else ""
        suffix = f" ({argument});\n"
        if not return_result:
            suffix += "            return true;\n"
        yield prefix, binding.handler_start, binding.handler, suffix


def integer_fields(code):
    # Only class-level declarations: local variables can shadow string fields.
    masked = VALA_LITERAL.sub(" ", code)
    depth = 0
    fields = set()
    for token in re.finditer(rf"[{{}}]|\bint\s+({IDENTIFIER})\s*(?=[;=])", masked):
        if token[0] == "{":
            depth += 1
        elif token[0] == "}":
            depth -= 1
        elif depth == 0:
            fields.add(token[1])
    return fields


def generate_page(source, filename, *, for_completion=False, build_browser=False):
    directives, values, markup, markup_start, code, code_start = split_page(
        source, for_completion=for_completion
    )
    name = directives.get("component", "")
    if not re.fullmatch(r"[A-Z][A-Za-z0-9_]*", name):
        if not for_completion:
            raise PageError("@component doit déclarer un nom de classe Vala", *values.get("component", (0, 0)))
        name = "EditorPage"
    state_value = directives.get("state", "")
    state = re.fullmatch(rf"({IDENTIFIER})[ \t]+([a-zA-Z0-9_-]{{1,32}})", state_value)
    if "state" in directives and not state and not for_completion:
        raise PageError("@state attend un nom de collection et une version : @state elements v1", *values["state"])
    state_field, state_version = state.groups() if state else (None, None)
    if for_completion:
        if not state_field and (field := re.match(IDENTIFIER, state_value)):
            state_field = field[0]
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
        route_setting = next((key for key in directives if key in ("title", "rendermode", "prerender")), None)
        if route_setting:
            raise PageError("@title, @rendermode et @prerender configurent une route @page", *values[route_setting])

    prefix = f"""// Generated from {filename}.
internal class {name} : ValaReborn.Component {{
"""
    if state_field:
        prefix += LIST_ITEM + f"    private VrListItem[] {state_field} = {{}};\n\n" + LIST_SUPPORT
    prefix += "    public override string render () {\n"
    fragments = [prefix]
    length = len(prefix)
    mappings = []
    parts, bindings = template_parts(markup, markup_start, state_field, for_completion=for_completion,
                                     int_fields=integer_fields(code))
    browser_properties = browser_asset = ""
    if build_browser and requested_mode in ("InteractiveWebAssembly", "InteractiveAuto"):
        browser_properties, browser_asset = build_wasm_page(
            source, filename, name, values["rendermode"], parts, bindings, code, code_start,
            state_field, state_version)
    escape = "vr_escape" if state_field else "GLib.Markup.escape_text"
    for before, offset, text, after in render_statements(parts, escape):
        if offset is not None:
            mappings.append((offset, length + len(before), len(text)))
        fragment = before + text + after
        fragments.append(fragment)
        length += len(fragment)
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
    suffix = "    }\n" + browser_properties + register
    if bindings:
        if any(binding.kind == "bind_int" for binding in bindings):
            suffix += WASM_PARSE_INT.replace("private bool", "private static bool")
        dispatch = "public override bool dispatch_payload"
        if state_field:
            suffix += f"""
    public override bool dispatch_payload (int event_id, string payload) {{
        var previous = this.{state_field};
        if (vr_handle (event_id, payload) && vr_list_valid (this.{state_field}))
            return true;
        this.{state_field} = (owned) previous;
        return false;
    }}
"""
            dispatch = "private bool vr_handle"
        suffix += f"\n    {dispatch} (int event_id, string payload) {{\n        switch (event_id) {{\n"
        for before, start, handler, after in dispatch_cases(bindings, list_state=bool(state_field)):
            mappings.append((start, length + len(suffix) + len(before), len(handler)))
            suffix += before + handler + after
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
WASM_FIELD = re.compile(
    r'(?:(?:private|public)\s+)?(int|bool|string)\s+([a-zA-Z_]\w*)'
    r'\s*(?:=\s*(?:-?\s*[0-9]+|true|false|"[^"\\\x00-\x1f\x7f-\x9f]*"))?\s*;'
)
WASM_METHOD = re.compile(r"(?:(?:private|public)\s+)?[\w?]+\s+([a-zA-Z_]\w*)\s*\([^{};]*\)\s*\{")


def portable_members(code, offset, name, state_field):
    # Mask comments and strings without moving positions used for diagnostics.
    masked = VALA_LITERAL.sub(lambda match: re.sub(r"[^\n]", " ", match[0]), code)
    if re.search(r"\boverride\s+string\s*\?\s+wasm_module\s*\{", masked):
        return None  # The application already supplies a module and its state contract.
    # Native creation initializes the state sent to the browser. The browser
    # restores that state directly and never runs the native constructor.
    constructor = re.compile(
        rf"(?:(?:public|private|internal|protected)\s+)?{re.escape(name)}"
        r"(?:\s*\.\s*\w+)?\s*\([^{};]*\)\s*(?:throws\s+[\w.,\s]+)?\{"
    )
    fields = {}
    members = []
    method_names = set()
    cursor = 0
    while match := re.search(r"\S", masked[cursor:]):
        cursor += match.start()
        declaration = WASM_FIELD.match(code, cursor)
        if declaration:
            field_type, field = declaration.groups()
            if state_field and field == state_field:
                raise PageError("champ en conflit avec la collection @state : " + field,
                                offset + declaration.start(2), offset + declaration.end(2))
            if field in fields:
                raise PageError("champ WebAssembly déclaré plusieurs fois : " + field,
                                offset + declaration.start(2), offset + declaration.end(2))
            fields[field] = field_type
            cursor = declaration.end()
            continue
        native_constructor = constructor.match(masked, cursor)
        callable_member = native_constructor or WASM_METHOD.match(masked, cursor)
        if callable_member:
            depth = 1
            for brace in re.finditer(r"[{}]", masked[callable_member.end():]):
                depth += 1 if brace[0] == "{" else -1
                if depth == 0:
                    end = callable_member.end() + brace.end()
                    if not native_constructor:
                        members.append((code[cursor:end], offset + cursor))
                        method_names.add(callable_member.group(1))
                    cursor = end
                    break
            else:
                message = "constructeur non fermé" if native_constructor else "méthode WebAssembly non fermée"
                raise PageError(message, offset + cursor, offset + callable_member.end())
            continue
        raise PageError("cette déclaration ne peut pas être compilée automatiquement en WebAssembly : "
                        "utilisez des champs int, bool ou string et des méthodes Vala portables",
                        offset + cursor, offset + cursor + 1)
    return fields, members, method_names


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

WASM_PARSE_INT = r"""
private bool vr_parse_int (ref unowned string cursor, out int value) {
    char* digits = (char*) cursor;
    bool negative = *digits == '-';
    if (negative)
        digits++;
    value = 0;
    if (*digits < '0' || *digits > '9')
        return false;
    uint64 magnitude = 0;
    while (*digits >= '0' && *digits <= '9') {
        magnitude = magnitude * 10 + (uint64) (*digits - '0');
        if (magnitude > (negative ? 2147483648UL : 2147483647UL))
            return false;
        digits++;
    }
    value = (int) (negative ? 0U - (uint) magnitude : (uint) magnitude);
    cursor = (string) digits;
    return true;
}
"""


LIST_ITEM = """
    private struct VrListItem {
        public string id;
        public string text;
    }

"""

LIST_ENCODE = r"""
    private static string vr_list_encode (VrListItem[] items, string prefix) {
        string state = prefix;
        foreach (var item in items)
            state += item.id + "\t" + item.text + "\n";
        return state;
    }
"""

LIST_SUPPORT = r"""
    private const int VR_LIST_MAX_ITEMS = 64;
    private const int VR_LIST_MAX_ID_BYTES = 64;
    private const int VR_LIST_MAX_TEXT_BYTES = 4096;
    private const string VR_LIST_ID_CHARS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_-";

    [CCode (cname = "strndup", cheader_filename = "string.h")]
    private static extern string vr_copy_bytes (string text, size_t count);
    [CCode (cname = "strcspn", cheader_filename = "string.h")]
    private static extern size_t vr_span_until (string text, string delimiters);
    [CCode (cname = "strspn", cheader_filename = "string.h")]
    private static extern size_t vr_span_in (string text, string alphabet);

    private static unowned string vr_tail (string text, int offset) {
        return (string) ((char*) text + offset);
    }

    private static bool vr_list_valid_text (string text) {
        int length = text.length;
        if (length == 0 || length > VR_LIST_MAX_TEXT_BYTES)
            return false;
        uint8* bytes = (uint8*) text;
        for (int i = 0; i < length;) {
            uint first = bytes[i++];
            if (first < 0x80) {
                if (first == '\r' || first == '\n')
                    return false;
                continue;
            }
            if (first < 0xc2 || first > 0xf4)
                return false;
            int extra;
            uint value, minimum;
            if (first < 0xe0) {
                extra = 1;
                value = first & 0x1f;
                minimum = 0x80;
            } else if (first < 0xf0) {
                extra = 2;
                value = first & 0x0f;
                minimum = 0x800;
            } else {
                extra = 3;
                value = first & 0x07;
                minimum = 0x10000;
            }
            if (length - i < extra)
                return false;
            for (; extra > 0; extra--) {
                uint byte = bytes[i++];
                if ((byte & 0xc0) != 0x80)
                    return false;
                value = (value << 6) | (byte & 0x3f);
            }
            if (value < minimum || value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff))
                return false;
        }
        return true;
    }

    private static bool vr_list_valid (VrListItem[] items) {
        if (items.length > VR_LIST_MAX_ITEMS)
            return false;
        for (int i = 0; i < items.length; i++) {
            unowned string? id = items[i].id;
            unowned string? text = items[i].text;
            if (id == null || id.length == 0 || id.length > VR_LIST_MAX_ID_BYTES ||
                vr_span_in (id, VR_LIST_ID_CHARS) != id.length ||
                text == null || !vr_list_valid_text (text))
                return false;
            for (int j = 0; j < i; j++) {
                if (items[j].id == id)
                    return false;
            }
        }
        return true;
    }

    // Keep UTF-8 bytes intact: HTML interprets numeric references for several C1
    // controls as Windows-1252 characters.
    private static string vr_escape (string text) {
        string escaped = "";
        for (;;) {
            int size = (int) vr_span_until (text, "&<>\"'");
            escaped += vr_copy_bytes (text, size);
            text = vr_tail (text, size);
            switch (((char*) text)[0]) {
                case '&': escaped += "&amp;"; break;
                case '<': escaped += "&lt;"; break;
                case '>': escaped += "&gt;"; break;
                case '"': escaped += "&quot;"; break;
                case '\'': escaped += "&apos;"; break;
                default: return escaped;
            }
            text = vr_tail (text, 1);
        }
    }
"""

WASM_LIST_DECODE_ITEMS = r"""
private bool vr_list_decode_items (string row_start, out VrListItem[] items) {
    items = {};
    VrListItem[] restored = {};
    unowned string row = row_start;
    while (row.length != 0) {
        if (restored.length >= VR_LIST_MAX_ITEMS)
            return false;
        int id_size = (int) vr_span_until (row, "\t\r\n");
        if (id_size > VR_LIST_MAX_ID_BYTES || ((char*) row)[id_size] != '\t')
            return false;
        unowned string text = vr_tail (row, id_size + 1);
        int text_size = (int) vr_span_until (text, "\r\n");
        if (text_size > VR_LIST_MAX_TEXT_BYTES || ((char*) text)[text_size] != '\n')
            return false;
        restored += VrListItem () { id = vr_copy_bytes (row, id_size), text = vr_copy_bytes (text, text_size) };
        row = vr_tail (text, text_size + 1);
    }
    if (!vr_list_valid (restored))
        return false;
    items = (owned) restored;
    return true;
}
"""

WASM_LIST_DECODE = WASM_LIST_DECODE_ITEMS + r"""
private bool vr_list_decode (string state, out VrListItem[] items) {
    items = {};
    if (Posix.strncmp (state, VR_LIST_PREFIX, VR_LIST_PREFIX.length) != 0)
        return false;
    return vr_list_decode_items (vr_tail (state, VR_LIST_PREFIX.length), out items);
}
"""


WASM_UTF8_SUPPORT = r"""
private const int VR_SCALAR_MAX_TEXT_BYTES = 4096;

private static bool vr_valid_utf8 (string text, int max_bytes) {
    int length = text.length;
    if (length > max_bytes)
        return false;
    uint8* bytes = (uint8*) text;
    for (int i = 0; i < length;) {
        uint first = bytes[i++];
        if (first < 0x80)
            continue;
        if (first < 0xc2 || first > 0xf4)
            return false;
        int extra;
        uint value, minimum;
        if (first < 0xe0) {
            extra = 1;
            value = first & 0x1f;
            minimum = 0x80;
        } else if (first < 0xf0) {
            extra = 2;
            value = first & 0x0f;
            minimum = 0x800;
        } else {
            extra = 3;
            value = first & 0x07;
            minimum = 0x10000;
        }
        if (length - i < extra)
            return false;
        for (; extra > 0; extra--) {
            uint byte = bytes[i++];
            if ((byte & 0xc0) != 0x80)
                return false;
            value = (value << 6) | (byte & 0x3f);
        }
        if (value < minimum || value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff))
            return false;
    }
    return true;
}
"""

WASM_TEXT_SUPPORT = r"""
[CCode (cname = "strndup", cheader_filename = "string.h")]
private static extern string vr_copy_bytes (string text, size_t count);
[CCode (cname = "strcspn", cheader_filename = "string.h")]
private static extern size_t vr_span_until (string text, string delimiters);

private static unowned string vr_tail (string text, int offset) {
    return (string) ((char*) text + offset);
}

private static string vr_escape (string text) {
    string escaped = "";
    for (;;) {
        int size = (int) vr_span_until (text, "&<>\"'");
        escaped += vr_copy_bytes (text, size);
        text = vr_tail (text, size);
        switch (((char*) text)[0]) {
            case '&': escaped += "&amp;"; break;
            case '<': escaped += "&lt;"; break;
            case '>': escaped += "&gt;"; break;
            case '"': escaped += "&quot;"; break;
            case '\'': escaped += "&apos;"; break;
            default: return escaped;
        }
        text = vr_tail (text, 1);
    }
}
""" + WASM_UTF8_SUPPORT


def scalar_state(fields, *, state_field=None, state_version=None):
    has_string = "string" in fields.values()
    # Keep the original format for single/multiple int, int+bool and pure @state components.
    # The field names, types and @state version identify the layout so stale state cannot be restored.
    if state_field:
        prefix = (f"valareborn-state:{state_version}:"
                  + ",".join(f"{name}={kind}" for name, kind in fields.items()) + ":")
    elif has_string:
        prefix = "valareborn-fields:" + ",".join(f"{name}={kind}" for name, kind in fields.items()) + ":"
    elif "bool" in fields.values():
        prefix = "valareborn-scalars:" + ",".join(f"{name}={kind}" for name, kind in fields.items()) + ":"
    else:
        prefix = "valareborn-ints:" + ",".join(fields) + ":" if len(fields) > 1 else ""
    quoted_prefix = vala_string(prefix)

    def browser_expr(field, kind):
        if kind == "int":
            return f"vr_decimal (this.{field})"
        if kind == "bool":
            return f'(this.{field} ? "1" : "0")'
        return f'vr_decimal (this.{field}.length) + ":" + this.{field}'

    def native_expr(field, kind):
        if kind == "int":
            return f"this.{field}.to_string ()"
        if kind == "bool":
            return f'(this.{field} ? "1" : "0")'
        return f'(this.{field} ?? "").length.to_string () + ":" + (this.{field} ?? "")'

    browser = ' + "," + '.join(browser_expr(field, kind) for field, kind in fields.items())
    native = ' + "," + '.join(native_expr(field, kind) for field, kind in fields.items())
    if prefix:
        browser = f"{quoted_prefix} + {browser}"
        native = f"{quoted_prefix} + {native}"

    checks = "".join(
        f"    if (this.{field} == null || !vr_valid_utf8 (this.{field}, VR_SCALAR_MAX_TEXT_BYTES))\n"
        f"        return null;\n"
        for field, kind in fields.items() if kind == "string"
    )
    if state_field:
        serialize_method = (
            f"public string? vr_serialize () {{\n"
            f"{checks}"
            f"    if (!vr_list_valid (this.{state_field}))\n"
            f"        return null;\n"
            f"    return vr_list_encode (this.{state_field}, {browser} + \"\\n\");\n"
            f"}}"
        )
        max_list_len = 64 * (64 + 4096 + 2)
        max_len = (len(prefix) + sum(4102 if kind == "string" else 12 for kind in fields.values())
                   + len(fields) + 1 + max_list_len)
        native = f"vr_list_encode (this.{state_field}, {native} + \"\\n\")"
    elif has_string:
        serialize_method = f"public string? vr_serialize () {{\n{checks}    return {browser};\n}}"
        max_len = len(prefix) + sum(4102 if kind == "string" else 12 for kind in fields.values()) + len(fields)
    else:
        serialize_method = f"public string vr_serialize () {{ return {browser}; }}"
        max_len = len(prefix) + 12 * len(fields) - 1

    decode = ["private bool vr_decode_ints (string state, out VrPage page) {",
              "    page = VrPage ();" if state_field else "    page = { 0 };",
              f"    if (state.length > {max_len})",
              "        return false;",
              "    unowned string cursor = state;"]
    if prefix:
        decode.extend((
            f"    if (Posix.strncmp (state, {quoted_prefix}, {len(prefix)}) != 0)",
            "        return false;",
            f"    cursor = (string) ((char*) state + {len(prefix)});",
        ))
    decode.append("    int value;")
    for index, (field, kind) in enumerate(fields.items()):
        if kind == "string":
            decode.extend((
                "    if (!vr_parse_int (ref cursor, out value) || value < 0 || value > VR_SCALAR_MAX_TEXT_BYTES)",
                "        return false;",
                "    if (((char*) cursor)[0] != ':')",
                "        return false;",
                "    cursor = (string) ((char*) cursor + 1);",
                "    if (cursor.length < value)",
                "        return false;",
                f"    page.{field} = vr_copy_bytes (cursor, (size_t) value);",
                f"    if (!vr_valid_utf8 (page.{field}, VR_SCALAR_MAX_TEXT_BYTES))",
                "        return false;",
                "    cursor = (string) ((char*) cursor + value);",
            ))
        else:
            decode.extend((
                "    if (!vr_parse_int (ref cursor, out value))",
                "        return false;",
            ))
            if kind == "bool":
                decode.extend(("    if (value != 0 && value != 1)", "        return false;",
                               f"    page.{field} = value != 0;"))
            else:
                decode.append(f"    page.{field} = value;")
        if index < len(fields) - 1:
            decode.extend(("    if (((char*) cursor)[0] != ',')", "        return false;",
                           "    cursor = (string) ((char*) cursor + 1);"))
    if state_field:
        decode.extend((
            "    if (((char*) cursor)[0] != '\\n')",
            "        return false;",
            "    cursor = (string) ((char*) cursor + 1);",
            "    VrListItem[] items;",
            "    if (!vr_list_decode_items (cursor, out items))",
            "        return false;",
            f"    page.{state_field} = (owned) items;",
            "    string? canonical = page.vr_serialize ();",
            "    return canonical != null && state == canonical;",
            "}",
        ))
    elif has_string:
        decode.extend((
            "    if (((char*) cursor)[0] != '\\0')",
            "        return false;",
            "    string? canonical = page.vr_serialize ();",
            "    return canonical != null && state == canonical;",
            "}",
        ))
    else:
        decode.extend(("    return state == page.vr_serialize ();", "}"))
    return serialize_method, native, "\n".join(decode)


def build_wasm_page(source, filename, name, mode_span, parts, bindings, code, code_start,
                    state_field, state_version):
    portable = portable_members(code, code_start or 0, name, state_field)
    if portable is None:
        return "", ""
    fields, methods, method_names = portable
    has_string = "string" in fields.values()
    combined_state = bool(state_field and fields)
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

    if state_field:
        emit(LIST_ITEM.strip())
        if not fields:
            prefix = vala_string(f"valareborn-list:{state_version}\n")
            emit(f"private const string VR_LIST_PREFIX = {prefix};")
        emit(LIST_ENCODE)
        emit(LIST_SUPPORT)
        if has_string:
            emit(WASM_UTF8_SUPPORT)
        emit(WASM_LIST_DECODE_ITEMS if combined_state else WASM_LIST_DECODE)
    elif has_string:
        emit(WASM_TEXT_SUPPORT)
    emit("private struct VrPage {")
    if state_field and not fields:
        emit(f"""private VrListItem[] {state_field};
public VrPage (owned VrListItem[] items) {{
    this.{state_field} = (owned) items;
}}
public string? vr_serialize () {{
    if (!vr_list_valid (this.{state_field}))
        return null;
    return vr_list_encode (this.{state_field}, VR_LIST_PREFIX);
}}""")
    else:
        if state_field:
            emit(f"public VrListItem[] {state_field};")
        for field, kind in fields.items():
            emit(f"public {kind} {field};")
        if not fields:
            emit("int unused;")
        else:
            serialize_method, native_int_state, decode = scalar_state(
                fields, state_field=state_field, state_version=state_version
            )
            emit(serialize_method)
    for method, offset in methods:
        emit(method, offset)
    emit("public bool vr_handle (int vr_event, string payload) {\nswitch (vr_event) {")
    for binding in bindings:
        if binding.kind == "bind_text":
            if fields.get(binding.handler) != "string":
                raise PageError("en WebAssembly automatique, @bind sur un champ texte attend un champ string",
                                binding.handler_start, binding.handler_start + len(binding.handler))
        elif binding.kind == "bind_int":
            if fields.get(binding.handler) != "int":
                raise PageError("@bind attend un champ int", binding.handler_start,
                                binding.handler_start + len(binding.handler))
        elif binding.kind == "bind_checkbox":
            if fields.get(binding.handler) != "bool":
                raise PageError("en WebAssembly automatique, @bind sur une case à cocher attend un champ bool",
                                binding.handler_start, binding.handler_start + len(binding.handler))
        elif binding.kind != "event":
            raise PageError("liaison non prise en charge en WebAssembly automatique",
                            binding.handler_start, binding.handler_start + len(binding.handler))
    for before, offset, text, after in dispatch_cases(bindings, list_state=bool(state_field)):
        emit(before.rstrip())
        emit(text + after.strip("\n"), offset)
    emit("default: return false; }\n}")
    emit("public string vr_render () {")
    for before, offset, text, after in render_statements(
        parts, "vr_escape", fields,
        state_field=state_field,
        method_names=method_names if state_field else None,
    ):
        # The concatenation operator may precede the interpolated expression on its own line.
        statement = (before + text + after).rstrip("\n")
        if offset is not None and "\n" in statement:
            prefix, statement = statement.split("\n", 1)
            emit(prefix)
        emit(statement, offset)
    emit("}\n}")
    native_encoder = ""
    if state_field and not fields:
        emit(WASM_DECIMAL)
        canonical_state = "vr_list_decode (state, out items)"
        temporary = "VrListItem[] items;"
        initial = f"""if (!vr_list_decode (state, out items))
        return INVALID;
    VrPage page = VrPage ((owned) items);"""
        serialized = "page.vr_serialize ()"
        native_encoder = LIST_ENCODE
        native_state = f"vr_list_encode (this.{state_field}, {prefix})"
    else:
        canonical_state = 'state == ""'
        temporary = ""
        initial = "VrPage page = { 0 };"
        serialized = native_state = '""'
        if fields:
            emit(WASM_DECIMAL)
            emit(WASM_PARSE_INT)
            emit(decode)
            canonical_state = "vr_decode_ints (state, out page)"
            temporary = "VrPage page;"
            initial = "if (!vr_decode_ints (state, out page))\n        return INVALID;"
            serialized = "page.vr_serialize ()"
            native_state = native_int_state
            if combined_state:
                native_encoder = LIST_ENCODE
    emit(f"""
public bool vr_text_validate (string state) {{
    {temporary}
    return {canonical_state};
}}
public string vr_text_view (string state) {{
    {temporary}
    {initial.replace("INVALID", '""')}
    return page.vr_render ();
}}
public string? vr_text_dispatch (string state, int event_id, string payload) {{
    {temporary}
    {initial.replace("INVALID", "null")}
    if (!page.vr_handle (event_id, payload))
        return null;
    return {serialized};
}}
""")
    wasm = compile_wasm("\n".join(browser_source), filename, source_lines, mode_span)
    encoded = base64.b64encode(wasm).decode("ascii")
    literals = " +\n            ".join(f'"{encoded[i:i + 96]}"' for i in range(0, len(encoded), 96))
    url = f"/_vr/pages/{name}.wasm"
    properties = native_encoder + f"""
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


def check_page(path):
    """Validate a .vr page without compiling Wasm or writing generated files (for editor quickfix)."""
    source = path.read_text(encoding="utf-8")
    try:
        generate_page(source, str(path), build_browser=False)
    except PageError as error:
        line = source.count("\n", 0, error.start) + 1
        last_nl = source.rfind("\n", 0, error.start)
        col = error.start - last_nl
        raise ValueError(f"{path}:{line}:{col}: error: {error}") from None


if __name__ == "__main__":
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "--check":
            check_page(Path(sys.argv[2]))
        elif len(sys.argv) == 3:
            compile_page(Path(sys.argv[1]), Path(sys.argv[2]))
        else:
            raise SystemExit("Usage : pages.py <entree.vr> <sortie.vala> | pages.py --check <entree.vr>")
    except (OSError, ValueError) as error:
        raise SystemExit(str(error)) from None
