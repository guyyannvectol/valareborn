const vscode = require('vscode');
const { execFile } = require('node:child_process');
const { join } = require('node:path');
const { getLanguageService, newHTMLDataProvider } = require('vscode-html-languageservice');
const { TextDocument } = require('vscode-languageserver-textdocument');
const { ValaCompletion } = require('./vala.cjs');

const language = 'valareborn';
const metadata = require('./dist/metadata.json');
const html = getLanguageService({
    customDataProviders: [newHTMLDataProvider('valareborn', {
        version: 1.1,
        tags: [
            { name: 'button', attributes: [
                { name: '@onclick', description: 'Méthode Vala appelée au clic, sans argument.' },
            ] },
            { name: 'form', attributes: [
                { name: '@onsubmit', description: 'Méthode Vala recevant la valeur du champ vr-payload.' },
            ] },
        ],
    })],
});

function snapshotFor(document) {
    const source = document.getText().replace(/\r\n?/g, '\n');
    return TextDocument.create(document.uri.toString(), language, document.version, source);
}

function analyze(snapshot) {
    return new Promise((resolve, reject) => {
        const worker = execFile('python3', ['-B', join(__dirname, 'page_bridge.py')], {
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
        worker.stdin.end(JSON.stringify(snapshot.getText()));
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

function completeDirective(snapshot, lineStart, offset, header, inHeader) {
    const source = snapshot.getText();
    const prefix = source.slice(lineStart, offset);
    const newline = source.indexOf('\n', offset);
    const lineEnd = newline < 0 ? source.length : newline;
    const directive = /^@(\w+) +/.exec(prefix);
    if (inHeader && directive) {
        const values = {
            component: [['NomDeComposant', '${1:NomDeComposant}']],
            page: [['"/chemin/"', '"/${1:chemin}/"']],
            title: [['"Titre"', '"${1:Titre}"']],
            rendermode: metadata.modes,
            prerender: metadata.prerender,
        }[directive[1]];
        const valueStart = lineStart + directive[0].length;
        const value = source.slice(valueStart, lineEnd).trimEnd();
        return directiveItems(snapshot, valueStart, Math.max(offset, valueStart + value.length), values ?? []);
    }
    if (!/^@\w*$/.test(prefix) && prefix !== '') {
        return undefined;
    }
    const nameEnd = offset + /^\w*/.exec(source.slice(offset, lineEnd))[0].length;
    if (!prefix && source[lineStart] !== '\n' && lineStart !== source.length) {
        return undefined;
    }
    const hasValue = !!source.slice(nameEnd, lineEnd).trim();
    const canInsertCode = !hasValue && !source.slice(lineEnd).trim();
    if (!inHeader) {
        return prefix && canInsertCode ? directiveItems(snapshot, lineStart, nameEnd, [
            ['@code', '@code {\n\t$0\n}'],
        ]) : undefined;
    }
    const used = new Set(Array.from(header.matchAll(/^@(\w+) /gm), match => match[1]));
    const snippets = {
        component: '@component ${1:NomDeComposant}',
        page: '@page "/${1:chemin}/"',
        title: '@title "${1:Titre}"',
        rendermode: '@rendermode ${1|' + metadata.modes.join(',') + '|}',
        prerender: '@prerender ${1|' + metadata.prerender.join(',') + '|}',
    };
    const values = metadata.directives.filter(name => !used.has(name)).map(
        name => ['@' + name, hasValue ? undefined : snippets[name]],
    );
    if (header && canInsertCode) {
        // A blank line separates the header from a code-only body.
        values.push(['@code', '\n@code {\n\t$0\n}']);
    }
    return directiveItems(snapshot, lineStart, nameEnd, values);
}

function completionContext(snapshot, offset) {
    const source = snapshot.getText();
    const lineStart = offset === 0 ? 0 : source.lastIndexOf('\n', offset - 1) + 1;
    const header = /^(?:@[^\n]*(?:\n|$))*/.exec(source)[0];
    const code = /^@code[ \t]*\{[ \t]*\n/m.exec(source.slice(header.length));
    const markupEnd = code ? header.length + code.index : source.length;
    if (code && offset >= markupEnd + code[0].length) {
        const end = /\n\}\s*$/.exec(source);
        return { vala: !end || offset <= end.index + 1 };
    }
    const markup = source.slice(header.length, markupEnd);
    for (const expression of markup.matchAll(/\{\{[\s\S]*?(?:\}\}|$)/g)) {
        const start = header.length + expression.index;
        const closingLength = expression[0].endsWith('}}') ? 2 : 0;
        if (start + 2 <= offset && offset <= start + expression[0].length - closingLength) {
            return { vala: true };
        }
    }
    const previousHeader = source.slice(0, lineStart);
    const inHeader = lineStart <= header.length;
    const directive = completeDirective(snapshot, lineStart, offset, previousHeader, inHeader);
    if (directive !== undefined) {
        return { directive };
    }
    if (offset < header.length || offset > markupEnd) {
        return {};
    }
    const mask = text => text.replace(/[^\n]/g, ' ');
    const masked = mask(header) + markup.replace(/\{\{[\s\S]*?(?:\}\}|$)/g, mask) +
        mask(source.slice(markupEnd));
    return { html: TextDocument.create(snapshot.uri, 'html', snapshot.version, masked) };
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

    function resultFor(state) {
        state.result ??= analyze(state.snapshot).catch(error => {
            log.appendLine(error.message);
            return { diagnostics: [] };
        });
        return state.result;
    }

    function schedule(document, delay) {
        if (document.languageId !== language) {
            return;
        }
        const state = stateFor(document);
        problems.delete(document.uri);
        clearTimeout(state.timer);
        state.timer = setTimeout(async () => {
            const result = await resultFor(state);
            if (states.get(document) !== state || document.version !== state.snapshot.version) {
                return;
            }
            problems.set(document.uri, result.diagnostics.map(item => {
                const severity = item.severity === 'warning' ? vscode.DiagnosticSeverity.Warning
                    : vscode.DiagnosticSeverity.Error;
                const diagnostic = new vscode.Diagnostic(
                    toRange(state.snapshot, item.start, item.end), item.message, severity,
                );
                diagnostic.source = item.source;
                return diagnostic;
            }));
        }, delay);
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
        vscode.workspace.onDidChangeConfiguration(event => {
            if (event.affectsConfiguration('valaReborn.valaLanguageServerPath')) {
                vala?.dispose();
                vala = undefined;
            }
        }),
        vscode.languages.registerCompletionItemProvider(language, {
            async provideCompletionItems(document, position, token) {
                const state = stateFor(document);
                const { snapshot } = state;
                const offset = snapshot.offsetAt(position);
                const completion = completionContext(snapshot, offset);
                if (completion.directive) {
                    return completion.directive;
                }
                if (completion.html) {
                    const parsed = html.parseHTMLDocument(completion.html);
                    return html.doComplete(completion.html, position, parsed).items.map(item => {
                        const range = item.textEdit?.range;
                        return completionItem(item, range && toRange(
                            snapshot, snapshot.offsetAt(range.start), snapshot.offsetAt(range.end),
                        ));
                    });
                }
                if (completion.vala) {
                    const result = await resultFor(state);
                    if (!result.generated || !result.valaOptions.length || token.isCancellationRequested) {
                        return [];
                    }
                    const executable = vscode.workspace.getConfiguration('valaReborn').get('valaLanguageServerPath');
                    try {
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
        }, '@', ' ', '<', '/', '.', '>', '=', '"', "'"),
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
