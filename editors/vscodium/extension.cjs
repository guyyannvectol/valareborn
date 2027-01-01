const vscode = require('vscode');
const { execFile } = require('node:child_process');
const { join } = require('node:path');
const { doComplete: completeEmmet } = require('@vscode/emmet-helper');
const { getLanguageService, newHTMLDataProvider, TokenType } = require('vscode-html-languageservice');
const { TextDocument } = require('vscode-languageserver-textdocument');
const { ValaCompletion } = require('./vala.cjs');

const language = 'valareborn';
const metadata = require('./dist/metadata.json');
const html = getLanguageService({
    customDataProviders: [newHTMLDataProvider('valareborn', {
        version: 1.1,
        globalAttributes: [
            { name: 'data-vr-focus', description: 'Clé stable pour restaurer le focus après le rendu.' },
            { name: 'data-vr-state', description: 'Élément dont le texte est mis à jour en mode WebAssembly.' },
        ],
        tags: [
            { name: 'button', attributes: [
                { name: '@onclick', description: 'Méthode Vala appelée au clic. Avec @state et data-vr-payload, retourne bool et reçoit la valeur de cet attribut.' },
                { name: 'data-vr-event', description: 'Identifiant entier de l’événement ValaReborn.' },
                { name: 'data-vr-payload', description: 'Valeur transmise avec l’événement.' },
            ] },
            { name: 'form', attributes: [
                { name: '@onsubmit', description: 'Méthode Vala recevant la valeur du champ vr-payload.' },
                { name: 'data-vr-event', description: 'Identifiant entier de l’événement ValaReborn.' },
            ] },
            { name: 'input', attributes: [
                { name: '@bind', description: 'Liaison bidirectionnelle sur l’événement change (champ string ou bool pour checkbox).' },
                { name: '@bind:input', description: 'Liaison bidirectionnelle à chaque saisie (événement input).' },
                { name: '@bind:after', description: 'Méthode Vala appelée après la mise à jour du champ lié.' },
            ] },
            { name: 'textarea', attributes: [
                { name: '@bind', description: 'Liaison bidirectionnelle sur l’événement change.' },
                { name: '@bind:input', description: 'Liaison bidirectionnelle à chaque saisie (événement input).' },
                { name: '@bind:after', description: 'Méthode Vala appelée après la mise à jour du champ lié.' },
            ] },
            { name: 'select', attributes: [
                { name: '@bind', description: 'Liaison bidirectionnelle sur l’événement change.' },
                { name: '@bind:input', description: 'Liaison bidirectionnelle sur l’événement input.' },
                { name: '@bind:after', description: 'Méthode Vala appelée après la mise à jour du champ lié.' },
            ] },
            { name: 'a', attributes: [
                { name: 'data-vr-full-load', description: 'Force une navigation HTTP classique.' },
            ] },
        ],
    })],
});
const codeMarker = new RegExp(metadata.codeMarker + '(?:\\n|$)', 'm');
const expressions = new RegExp(metadata.interpolation, 'g');
const loopLines = new RegExp(metadata.loopLine, 'gm');
const headerPattern = /^(?:@(?!code\b|if\b|else\b|endif\b|foreach\b|endforeach\b)[^\n]*(?:\n|$))*/;

function snapshotFor(document) {
    const source = document.getText().replace(/\r\n?/g, '\n');
    return TextDocument.create(document.uri.toString(), language, document.version, source);
}

function analyze(document, snapshot, mode) {
    const config = vscode.workspace.getConfiguration('valaReborn', document);
    const folder = vscode.workspace.getWorkspaceFolder(document.uri);
    const project = folder?.uri.scheme === 'file' && document.uri.scheme === 'file';
    const strings = name => {
        const values = config.get(name);
        return Array.isArray(values) ? values.filter(value => typeof value === 'string') : [];
    };
    return new Promise((resolve, reject) => {
        const worker = execFile('python3', ['-B', join(__dirname, 'page_bridge.py'), mode], {
            cwd: __dirname, timeout: 10000, maxBuffer: 8 * 1024 * 1024,
        }, (error, stdout) => {
            if (error) {
                reject(error);
                return;
            }
            try {
                resolve(JSON.parse(stdout));
            } catch (parseError) {
                reject(parseError);
            }
        });
        worker.stdin.on('error', reject);
        worker.stdin.end(JSON.stringify({
            source: snapshot.getText(),
            packages: strings('valaPackages'),
            root: project ? folder.uri.fsPath : undefined,
            active: project ? document.uri.fsPath : undefined,
            sources: project ? strings('diagnosticSources') : [],
        }));
    });
}

function toRange(snapshot, start, end) {
    const from = snapshot.positionAt(start);
    const to = snapshot.positionAt(end);
    return new vscode.Range(from.line, from.character, to.line, to.character);
}

function directiveItems(snapshot, start, end, values) {
    return values.map(value => {
        const [label, snippet] = typeof value === 'string' ? [value] : value;
        const item = new vscode.CompletionItem(label, vscode.CompletionItemKind.Keyword);
        item.range = toRange(snapshot, start, end);
        item.insertText = snippet ? new vscode.SnippetString(snippet) : label;
        return item;
    });
}

function completeDirective(snapshot, lineStart, offset, header, inHeader, hasCodeBlock) {
    const source = snapshot.getText();
    const prefix = source.slice(lineStart, offset);
    const newline = source.indexOf('\n', offset);
    const lineEnd = newline < 0 ? source.length : newline;
    const rawLine = source.slice(lineStart, lineEnd);
    const line = rawLine.trimEnd();
    const canInsertCode = !hasCodeBlock && !source.slice(lineEnd).trim() &&
        (!prefix || prefix.startsWith('@')) &&
        ('@code'.startsWith(line) || /^@code[ \t]*\{(?:[ \t]*\})?$/.test(line));
    const codeItems = canInsertCode && (prefix || header)
        ? directiveItems(snapshot, lineStart, lineEnd, [
            ['@code', `${inHeader && header ? '\n' : ''}@code {\n\t$0\n}`],
        ])
        : [];
    for (const item of codeItems) {
        item.filterText = '@code {';
    }

    const directive = /^@(\w+)[ \t]+/.exec(prefix);
    if (inHeader && directive) {
        const values = new Map([
            ['component', [['NomDeComposant', '${1:NomDeComposant}']]],
            ['page', [['"/chemin/"', '"/${1:chemin}/"']]],
            ['title', [['"Titre"', '"${1:Titre}"']]],
            ['rendermode', metadata.modes],
            ['prerender', metadata.prerender],
            ['state', [['collection v1', '${1:collection} ${2:v1}']]],
        ]).get(directive[1]);
        const valueStart = lineStart + /^@\w+[ \t]*/.exec(rawLine)[0].length;
        if (valueStart > offset) {
            return codeItems;
        }
        const value = source.slice(valueStart, lineEnd).trimEnd();
        return values
            ? directiveItems(snapshot, valueStart, Math.max(offset, valueStart + value.length), values)
            : codeItems;
    }
    if (!/^@\w*$/.test(prefix) && prefix !== '') {
        return codeItems;
    }
    const nameEnd = offset + /^\w*/.exec(source.slice(offset, lineEnd))[0].length;
    if (!prefix && source[lineStart] !== '\n' && lineStart !== source.length) {
        return codeItems;
    }
    const hasValue = !!source.slice(nameEnd, lineEnd).trim();
    if (!inHeader) {
        return codeItems;
    }
    const used = new Set(Array.from(header.matchAll(/^@(\w+)[ \t]|^@(factory)\r?$/gm),
        match => match[1] ?? match[2]));
    const snippets = {
        component: '@component ${1:NomDeComposant}',
        page: '@page "/${1:chemin}/"',
        title: '@title "${1:Titre}"',
        rendermode: '@rendermode ${1|' + metadata.modes.join(',') + '|}',
        prerender: '@prerender ${1|' + metadata.prerender.join(',') + '|}',
        state: '@state ${1:collection} ${2:v1}',
    };
    const values = metadata.directives.filter(name => !used.has(name)).map(
        name => ['@' + name, hasValue ? undefined : snippets[name]],
    );
    return [...directiveItems(snapshot, lineStart, nameEnd, values), ...codeItems];
}

function completionContext(snapshot, offset) {
    const source = snapshot.getText();
    const lineStart = offset === 0 ? 0 : source.lastIndexOf('\n', offset - 1) + 1;
    const header = headerPattern.exec(source)[0];
    const code = codeMarker.exec(source.slice(header.length));
    const markupEnd = code ? header.length + code.index : source.length;
    if (code?.[0].endsWith('\n') && offset >= markupEnd + code[0].length) {
        const codeStart = markupEnd + code[0].length;
        const end = /^\}[ \t\n]*$/.exec(source.slice(codeStart)) ||
            /\n\}[ \t\n]*$/.exec(source.slice(codeStart));
        const closing = end ? codeStart + end.index + (end[0].startsWith('\n') ? 1 : 0) : source.length;
        return offset <= closing ? { vala: source.slice(codeStart, offset) } : {};
    }
    const markup = source.slice(header.length, markupEnd);
    for (const expression of markup.matchAll(expressions)) {
        const start = header.length + expression.index;
        const closingLength = expression[1] ? 2 : 0;
        if (start + 2 <= offset && offset <= start + expression[0].length - closingLength) {
            return { vala: source.slice(start + 2, offset) };
        }
    }
    const previousHeader = source.slice(0, lineStart);
    const inHeader = lineStart <= header.length;
    const directive = completeDirective(snapshot, lineStart, offset, previousHeader, inHeader,
        Boolean(code && markupEnd !== lineStart));
    const state = /^@state[ \t]+([a-zA-Z_]\w*)/m.exec(header)?.[1];
    const loopPrefix = /^([ \t]*)(@\w*)$/.exec(source.slice(lineStart, offset));
    if (loopPrefix && (!inHeader || lineStart === header.length)) {
        const [, indent, prefix] = loopPrefix;
        const end = offset + /^\w*/.exec(source.slice(offset))[0].length;
        const collection = state ?? '${2:collection}';
        directive.push(...directiveItems(snapshot, lineStart + indent.length, end, [
            ['@if', '@if ${1:condition}\n\t$0\n@endif'],
            ['@else'],
            ['@endif'],
            ['@foreach', '@foreach ${1:item} in ' + collection + '\n\t$0\n@endforeach'],
            ['@endforeach'],
        ].filter(([label]) => label.startsWith(prefix))));
    }
    if (directive.length && offset !== lineStart) {
        return { directive };
    }
    if (offset < header.length || offset > markupEnd) {
        return {};
    }
    const mask = text => text.replace(/[^\n]/g, ' ');
    const masked = mask(header) + markup.replace(expressions, mask).replace(loopLines, mask) +
        mask(source.slice(markupEnd));
    return { directive, html: TextDocument.create(snapshot.uri, 'html', snapshot.version, masked) };
}

function inValaLiteral(prefix) {
    // Match whole literals so markers inside them (for example "https://") do not open comments.
    const tokens = /\/\/[^\n]*(\n|$)|\/\*[\s\S]*?(\*\/|$)|"""[\s\S]*?("""|$)|"(?:\\[^\n]|[^"\\\n])*\\?("|(?=\n|$))|'(?:\\[^\n]|[^'\\\n])*\\?('|(?=\n|$))/g;
    for (const match of prefix.matchAll(tokens)) {
        if (match.index + match[0].length === prefix.length) {
            return !match.slice(1).some(Boolean);
        }
    }
    return false;
}

function completionItem(item, range) {
    const kind = item.kind ? item.kind - 1 : vscode.CompletionItemKind.Text;
    const completion = new vscode.CompletionItem(item.label, kind);
    const text = item.textEdit?.newText ?? item.insertText ?? item.label;
    completion.insertText = item.insertTextFormat === 2 ? new vscode.SnippetString(text) : text;
    completion.range = range;
    completion.detail = item.detail;
    completion.sortText = item.sortText;
    completion.filterText = item.filterText;
    completion.commitCharacters = item.commitCharacters;
    if (item.documentation) {
        completion.documentation = item.documentation.kind === 'markdown'
            ? new vscode.MarkdownString(item.documentation.value)
            : item.documentation.value ?? item.documentation;
    }
    return completion;
}

function emmetItems(document, position, offset, config) {
    const scanner = html.createScanner(document.getText());
    for (let token = scanner.scan(); token !== TokenType.EOS; token = scanner.scan()) {
        if (scanner.getTokenEnd() >= offset) {
            return token === TokenType.Content
                ? completeEmmet(document, position, 'html', config) : undefined;
        }
    }
}

function activate(context) {
    const problems = vscode.languages.createDiagnosticCollection(language);
    const log = vscode.window.createOutputChannel('ValaReborn Pages');
    const states = new Map();
    let vala;

    function stateFor(document) {
        let state = states.get(document);
        if (state?.snapshot.version !== document.version) {
            clearTimeout(state?.timer);
            state = { snapshot: snapshotFor(document) };
            states.set(document, state);
        }
        return state;
    }

    function schedule(document, delay) {
        if (document.languageId !== language) {
            return;
        }
        const state = stateFor(document);
        problems.delete(document.uri);
        clearTimeout(state.timer);
        const timer = setTimeout(async () => {
            const diagnostics = await analyze(document, state.snapshot, '--diagnostics').catch(error => {
                log.appendLine(error.message);
                return [];
            });
            if (states.get(document) !== state || state.timer !== timer || document.version !== state.snapshot.version) {
                return;
            }
            problems.set(document.uri, diagnostics.map(item => {
                const severity = item.severity === 'warning' ? vscode.DiagnosticSeverity.Warning
                    : vscode.DiagnosticSeverity.Error;
                const diagnostic = new vscode.Diagnostic(
                    toRange(state.snapshot, item.start, item.end), item.message, severity,
                );
                diagnostic.source = item.source;
                return diagnostic;
            }));
        }, delay);
        state.timer = timer;
    }

    context.subscriptions.push(
        vscode.workspace.onDidOpenTextDocument(document => schedule(document, 0)),
        vscode.workspace.onDidChangeTextDocument(event => {
            if (event.contentChanges.length) {
                schedule(event.document, 200);
            }
        }),
        vscode.workspace.onDidCloseTextDocument(document => {
            if (states.has(document)) {
                clearTimeout(states.get(document).timer);
                states.delete(document);
                problems.delete(document.uri);
            }
        }),
        vscode.workspace.onDidSaveTextDocument(saved => {
            if (!/\.(vala|vr)$/.test(saved.uri.path)) {
                return;
            }
            const folder = vscode.workspace.getWorkspaceFolder(saved.uri);
            if (folder) {
                for (const [document, state] of states) {
                    const documentFolder = vscode.workspace.getWorkspaceFolder(document.uri);
                    if (document !== saved && documentFolder?.uri.toString() === folder.uri.toString() &&
                        vscode.workspace.getConfiguration('valaReborn', document).get('diagnosticSources')?.length) {
                        state.projection = undefined;
                        schedule(document, 0);
                    }
                }
            }
        }),
        vscode.workspace.onDidChangeConfiguration(event => {
            if (event.affectsConfiguration('valaReborn.valaLanguageServerPath')) {
                vala?.dispose();
                vala = undefined;
            }
            for (const [document, state] of states) {
                if (event.affectsConfiguration('valaReborn.valaPackages', document.uri) ||
                    event.affectsConfiguration('valaReborn.diagnosticSources', document.uri)) {
                    state.projection = undefined;
                    schedule(document, 0);
                }
            }
        }),
        vscode.languages.registerCompletionItemProvider(language, {
            async provideCompletionItems(document, position, token, request) {
                const state = stateFor(document);
                const { snapshot } = state;
                const offset = snapshot.offsetAt(position);
                const completion = completionContext(snapshot, offset);
                if (completion.html) {
                    const parsed = html.parseHTMLDocument(completion.html);
                    const emmet = emmetItems(completion.html, position, offset,
                        vscode.workspace.getConfiguration('emmet', document));
                    const proposals = html.doComplete(completion.html, position, parsed);
                    const items = [...(emmet?.items ?? []), ...proposals.items].map(item => {
                        const range = item.textEdit?.range;
                        return completionItem(item, range && toRange(
                            snapshot, snapshot.offsetAt(range.start), snapshot.offsetAt(range.end),
                        ));
                    });
                    return new vscode.CompletionList([...completion.directive, ...items],
                        Boolean(emmet?.isIncomplete || proposals.isIncomplete));
                }
                if (completion.directive) {
                    return new vscode.CompletionList(completion.directive, true);
                }
                if (completion.vala !== undefined) {
                    if ((request.triggerCharacter && request.triggerCharacter !== '.') ||
                        inValaLiteral(completion.vala)) {
                        return [];
                    }
                    const executable = vscode.workspace.getConfiguration('valaReborn').get('valaLanguageServerPath');
                    try {
                        state.projection ??= analyze(document, snapshot, '--completion');
                        const result = await state.projection;
                        if (!result.generated || !result.valaOptions.length || token.isCancellationRequested ||
                            document.version !== snapshot.version) {
                            return [];
                        }
                        vala ??= new ValaCompletion(executable, log);
                        const items = await vala.complete(result, offset, token);
                        if (document.version === snapshot.version && !token.isCancellationRequested) {
                            return items.map(item => {
                                const range = item.textEdit?.range;
                                return completionItem(item, range && toRange(snapshot, range.start, range.end));
                            });
                        }
                    } catch (error) {
                        log.appendLine(error.message);
                    }
                }
                return [];
            },
        }, '@', ' ', '<', '/', '.', '>', '=', '"', "'", '{', '#', '*', '+', '!', '&'),
        { dispose() {
            for (const state of states.values()) {
                clearTimeout(state.timer);
            }
            states.clear();
            vala?.dispose();
            problems.dispose();
            log.dispose();
        } },
    );
    vscode.workspace.textDocuments.forEach(document => schedule(document, 0));
}

module.exports = { activate };
