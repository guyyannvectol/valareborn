const assert = require('node:assert/strict');
const { writeFileSync } = require('node:fs');
const { setTimeout: delay } = require('node:timers/promises');
const vscode = require('vscode');

async function run() {
    const root = vscode.workspace.workspaceFolders[0].uri;
    const document = await vscode.workspace.openTextDocument(vscode.Uri.joinPath(root, 'pages', 'counter.vr'));
    const editor = await vscode.window.showTextDocument(document);
    const original = document.getText();
    assert.equal(document.languageId, 'valareborn');
    await vscode.extensions.getExtension('valareborn.valareborn-pages').activate();

    async function setSource(source) {
        const range = new vscode.Range(document.positionAt(0), document.positionAt(document.getText().length));
        assert(await editor.edit(edit => edit.replace(range, source)));
        assert(document.isDirty);
    }

    function at(needle, after = false) {
        const offset = document.getText().indexOf(needle);
        assert(offset >= 0, `Missing test marker: ${needle}`);
        return document.positionAt(offset + (after ? needle.length : 0));
    }

    async function suggest(position, label) {
        editor.selection = new vscode.Selection(position, position);
        const result = await vscode.commands.executeCommand(
            'vscode.executeCompletionItemProvider', document.uri, position,
        );
        const item = result.items.find(item => item.label === label);
        assert(item, `Missing ${label} at ${position.line}:${position.character}: ${
            result.items.slice(0, 20).map(item => item.label).join(', ')}`);
        return item;
    }

    async function apply(item) {
        const range = item.range?.replacing ?? item.range ?? editor.selection;
        if (item.insertText instanceof vscode.SnippetString) {
            assert(await editor.insertSnippet(item.insertText, range));
        } else {
            assert(await editor.edit(edit => edit.replace(range, item.insertText ?? item.label)));
        }
    }

    async function diagnostics(needle, origin, message) {
        const deadline = Date.now() + 8000;
        let current;
        do {
            current = vscode.languages.getDiagnostics(document.uri);
            if (needle) {
                const match = current.find(item => item.source === origin && item.message.includes(message));
                if (match) {
                    assert.equal(document.getText(match.range), needle);
                    return;
                }
            } else if (current.length === 0) {
                // Allow the debounce and the compiler process to publish this version.
                await delay(700);
                assert.deepEqual(vscode.languages.getDiagnostics(document.uri), []);
                return;
            }
            await delay(50);
        } while (Date.now() < deadline);
        assert.fail(`Missing diagnostic for ${needle}: ${JSON.stringify(current)}`);
    }

    await diagnostics();
    await setSource(original.replace('InteractiveServer', 'Inte'));
    const mode = await suggest(at('@rendermode Inte', true), 'InteractiveServer');
    await apply(mode);
    assert.equal(document.getText(), original);

    await setSource(original.replace('@title "Compteur"', '@ti\n@prerender '));
    await suggest(at('@ti', true), '@title');
    await suggest(at('@prerender ', true), 'true');
    await suggest(at('@prerender ', true), 'false');
    await setSource(original.slice(0, original.indexOf('@code')) + '@co');
    await suggest(at('\n@co', true), '@code');

    await setSource(original.replace('<h1>Compteur</h1>', '<sec'));
    const tag = await suggest(at('<sec', true), 'section');
    await apply(tag);
    assert(document.getText().includes('<section'));

    await setSource(original.replace('InteractiveServer', 'Invalide'));
    await diagnostics('Invalide', 'ValaReborn', 'mode de rendu inconnu');
    await vscode.commands.executeCommand('workbench.actions.view.problems');
    await setSource(original.replace('InteractiveServer', 'Static'));
    await diagnostics();

    const unicodeExpression = original.replace('count.to_string ()', '"é😀" + introuvable');
    await setSource(unicodeExpression);
    assert(await editor.edit(edit => edit.setEndOfLine(vscode.EndOfLine.CRLF)));
    assert.equal(document.eol, vscode.EndOfLine.CRLF);
    await diagnostics('introuvable', 'valac', 'does not exist');
    await setSource(original.replace('count++;', 'count = absent;'));
    await diagnostics('absent', 'valac', 'does not exist');
    await setSource(original.replace('count++;', 'count += 2;'));
    await diagnostics();

    if (process.env.VR_TEST_VLS) {
        await setSource(original.replace('count.to_string ()', '"é😀" + count.ab'));
        const expression = await suggest(at('"é😀" + count.ab', true), 'abs');
        await apply(expression);
        assert(document.getText().includes('{{ "é😀" + count.abs () }}'));

        await setSource(original.replace('count++;', 'count = count.ab;'));
        const member = await suggest(at('count.ab', true), 'abs');
        await apply(member);
        assert(document.getText().includes('count = count.abs ();'));
    }
    assert(document.isDirty);
    console.log(`VSCodium: VSIX, mode de rendu, HTML, diagnostics .vr/Vala${process.env.VR_TEST_VLS
        ? ', complétion VLS dans @code et interpolation' : ''}.`);
    writeFileSync(process.env.VR_TEST_PASSED, 'ok\n');
}

module.exports = { run };
