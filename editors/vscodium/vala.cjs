const { spawn } = require('node:child_process');
const { mkdtempSync, rmSync, writeFileSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join } = require('node:path');
const { pathToFileURL } = require('node:url');
const { createMessageConnection, StreamMessageWriter } = require('vscode-jsonrpc/node');
const { TextDocument } = require('vscode-languageserver-textdocument');

function timeout(promise, milliseconds) {
    let timer;
    const deadline = new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('Vala Language Server timed out')), milliseconds);
    });
    return Promise.race([promise, deadline]).finally(() => clearTimeout(timer));
}

class ValaCompletion {
    constructor(executable, log) {
        this.directory = mkdtempSync(join(tmpdir(), 'valareborn-vls-'));
        this.sequence = 0;
        this.process = spawn(executable, [], { cwd: this.directory });
        const client = this;
        // jsonrpc 8 rethrows failed writes inside an async Promise executor.
        // Dispose here to reject pending requests through the connection instead.
        class Writer extends StreamMessageWriter {
            async write(message) {
                if (client.disposed) return;
                try {
                    await super.write(message);
                } catch (error) {
                    client.stop(error);
                }
            }
        }
        this.stop = error => {
            if (!this.disposed && error) log.appendLine(error.message);
            this.dispose();
        };
        this.connection = createMessageConnection(this.process.stdout, new Writer(this.process.stdin));
        this.process.stderr.on('data', data => !this.disposed && log.append(data.toString()));
        this.connection.onError(([error]) => this.stop(error));
        this.connection.onClose(() => this.dispose());
        this.process.once('error', this.stop);
        this.process.once('exit', () => this.dispose());
        this.connection.listen();
        const initialize = this.connection.sendRequest('initialize', {
            processId: process.pid,
            rootUri: pathToFileURL(this.directory).href,
            capabilities: { textDocument: { completion: { completionItem: { snippetSupport: true } } } },
        });
        this.ready = timeout(initialize, 5000).then(async () => {
            if (this.disposed) return false;
            await this.connection.sendNotification('initialized', {});
            return !this.disposed;
        }).catch(error => {
            this.stop(error);
            return false;
        });
    }

    async complete(analysis, offset, token) {
        const mapping = analysis.mappings.find(([start, , length]) =>
            start <= offset && offset <= start + length);
        if (!mapping || !analysis.valaOptions.length || !(await this.ready) || this.disposed || token.isCancellationRequested) {
            return [];
        }
        const seq = ++this.sequence;
        const companionArgs = [];
        const tempFiles = [];
        for (const [index, entry] of (analysis.companionSources ?? []).entries()) {
            if (entry?.kind === 'vala' && typeof entry.path === 'string') {
                companionArgs.push(entry.path);
            } else if (entry?.kind === 'vr' && typeof entry.generated === 'string') {
                const file = join(this.directory, `companion-${seq}-${index}.vala`);
                writeFileSync(file, entry.generated, 'utf-8');
                companionArgs.push(file);
                tempFiles.push(file);
            }
        }
        // VLS accepts valac flags from the first line of a standalone Vala document.
        const options = [...analysis.valaOptions, ...companionArgs].map(arg => `'${arg.replace(/'/g, "'\\''")}'`);
        const preamble = `// valac ${options.join(' ')}\n`;
        const uri = pathToFileURL(join(this.directory, `page-${seq}.vala`)).href;
        const projected = TextDocument.create(uri, 'vala', 1, preamble + analysis.generated);
        const [start, generated, length] = mapping;
        const segment = preamble.length + generated;
        const position = projected.positionAt(segment + offset - start);
        const lineStart = projected.offsetAt({ line: position.line, character: 0 });
        const linePrefix = projected.getText().slice(lineStart, lineStart + position.character);
        // VLS 0.48 uses Unicode character columns for completion (not UTF-16).
        position.character = Array.from(linePrefix).length;
        const textDocument = { uri };
        try {
            await this.connection.sendNotification('textDocument/didOpen', {
                textDocument: { uri, languageId: 'vala', version: 1, text: projected.getText() },
            });
            if (this.disposed) return [];
            const result = await timeout(this.connection.sendRequest(
                'textDocument/completion', { textDocument, position }, token,
            ), 5000);
            const remap = point => {
                const line = projected.getText({
                    start: { line: point.line, character: 0 },
                    end: { line: point.line + 1, character: 0 },
                });
                const character = Array.from(line).slice(0, point.character).join('').length;
                return projected.offsetAt({ line: point.line, character }) - segment + start;
            };
            const mapRange = range => {
                const from = remap(range.start);
                const to = remap(range.end);
                return from >= start && to <= start + length ? { start: from, end: to } : undefined;
            };
            return (result?.items ?? result ?? []).flatMap(item => {
                if (item.additionalTextEdits?.length || item.command) {
                    return [];
                }
                const edit = item.textEdit;
                if (!edit) {
                    return [item];
                }
                const range = mapRange(edit.range ?? edit.replace);
                return range ? [{ ...item, textEdit: { newText: edit.newText, range } }] : [];
            });
        } catch (error) {
            if (this.disposed) return [];
            throw error;
        } finally {
            if (!this.disposed) {
                try {
                    await this.connection.sendNotification('textDocument/didClose', { textDocument });
                } catch (error) {
                    this.stop(error);
                }
            }
            for (const file of tempFiles) {
                rmSync(file, { force: true });
            }
        }
    }

    dispose() {
        if (!this.disposed) {
            this.disposed = true;
            this.connection.dispose();
            this.process.kill();
            rmSync(this.directory, { recursive: true, force: true });
        }
    }
}

module.exports = { ValaCompletion };
