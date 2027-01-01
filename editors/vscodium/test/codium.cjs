const assert = require('node:assert/strict');
const { writeFileSync } = require('node:fs');
const { setTimeout: delay } = require('node:timers/promises');
const vscode = require('vscode');

async function run() {
    const root = vscode.workspace.workspaceFolders[0].uri;
    const home = await vscode.workspace.openTextDocument(vscode.Uri.joinPath(root, 'pages', 'home.vr'));
    await vscode.window.showTextDocument(home);
    assert.equal(home.languageId, 'valareborn');
    const extension = vscode.extensions.getExtension('valareborn.valareborn-pages');
    const deadline = Date.now() + 5000;
    while (!extension.isActive && Date.now() < deadline) {
        await delay(50);
    }
    assert(extension.isActive, 'Opening a .vr file must activate the installed extension');
    const document = await vscode.workspace.openTextDocument(vscode.Uri.joinPath(root, 'pages', 'counter.vr'));
    let editor = await vscode.window.showTextDocument(document);
    const original = document.getText();
    assert.equal(document.languageId, 'valareborn');

    async function setSource(source) {
        const range = new vscode.Range(document.positionAt(0), document.positionAt(document.getText().length));
        assert(await editor.edit(edit => edit.replace(range, source)));
        assert(document.isDirty);
        // The editor updates its grammar and bracket tree after a buffer replacement.
        await delay(150);
    }

    function at(needle, after = false) {
        const offset = document.getText().indexOf(needle);
        assert(offset >= 0, `Missing test marker: ${needle}`);
        return document.positionAt(offset + (after ? needle.length : 0));
    }

    async function suggest(position, label, trigger) {
        editor.selection = new vscode.Selection(position, position);
        const result = await vscode.commands.executeCommand(
            'vscode.executeCompletionItemProvider', document.uri, position, trigger,
        );
        const item = result.items.find(item => item.label === label);
        assert(item, `Missing ${label} at ${position.line}:${position.character}: ${
            result.items.slice(0, 20).map(item => item.label).join(', ')}`);
        return item;
    }

    async function typeAt(needle, text) {
        const position = at(needle, true);
        editor.selection = new vscode.Selection(position, position);
        for (const character of text) {
            await vscode.commands.executeCommand('type', { text: character });
        }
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
    await setSource(original.replace('@title "Compteur"', '@title'));
    await suggest(at('@title', true), '@title');
    await setSource(original.replace('@title "Compteur"', '@fa'));
    await apply(await suggest(at('@fa', true), '@factory'));
    assert.equal(document.getText(), original.replace('@title "Compteur"', '@factory'));
    await diagnostics();
    await setSource(original.replace('InteractiveServer', 'InteractiveAut'));
    await apply(await suggest(at('@rendermode Inter', true), 'InteractiveAuto'));
    assert(document.getText().includes('@rendermode InteractiveAuto\n'));
    await setSource(original.slice(0, original.indexOf('@code')) + '@co');
    await suggest(at('\n@co', true), '@code');

    await setSource('@component CounterPage\n@code {');
    await apply(await suggest(at('@code {', true), '@code', '{'));
    assert.match(document.getText(), /^@component CounterPage\n\n@code \{\n[ \t]*\n\}$/);

    await setSource('@component CounterPage\n@code ');
    const opener = at('@code ', true);
    editor.selection = new vscode.Selection(opener, opener);
    await vscode.commands.executeCommand('type', { text: '{' });
    await delay(500);
    await vscode.commands.executeCommand('acceptSelectedSuggestion');
    assert.match(document.getText(), /^@component CounterPage\n\n@code \{\n[ \t]*\n\}$/);

    const method = '@component CounterPage\n\n@code {\n    private int do_something () ';
    await setSource(method + '\n}\n');
    const blockBrace = at('@code ', true);
    editor.selection = new vscode.Selection(blockBrace, blockBrace);
    await vscode.commands.executeCommand('editor.action.jumpToBracket');
    assert.equal(editor.selection.active.line, 4, 'The @code delimiters must form a bracket pair');
    await typeAt('do_something () ', '{');
    assert.equal(document.getText(), method + '{}\n}\n');
    assert.equal(editor.selection.active.character, '    private int do_something () {'.length);
    await vscode.commands.executeCommand('type', { text: '\n' });
    assert.match(document.getText(), /do_something \(\) \{\n[ \t]+\n    \}\n\}\n$/);

    for (const [prefix, text, expected] of [
        ['    private int f ', '(', '()'],
        ['    private int', '[', '[]'],
        ['    private string s = ', '"', '""'],
        ['    private char c = ', "'", "''"],
        ['    // commentaire ', '{', '{'],
        ['    private string s = "texte ', '{', '{'],
    ]) {
        const start = '@component CounterPage\n\n@code {\n';
        await setSource(start + prefix + '\n}\n');
        await typeAt(prefix, text);
        assert.equal(document.getText(), start + prefix + expected + '\n}\n');
    }

    await setSource('@component CounterPage\n\n<p>avant </p>');
    await typeAt('<p>avant ', '{{');
    assert.match(document.getText(), /<p>avant \{\{\}\}<\/p>/);

    await setSource('@component CounterPage\n\n<input value="">');
    await typeAt('value="', '{{');
    assert.match(document.getText(), /<input value="\{\{\}\}">/);

    const markupOnly = original.slice(0, original.indexOf('@code'));
    await setSource(markupOnly + 'div');
    await apply(await suggest(at('\ndiv', true), 'div'));
    assert.match(document.getText(), /\n<div><\/div>\s*$/);
    await setSource(document.getText().trimEnd() + '\n\n@cod');
    await apply(await suggest(at('\n@cod', true), '@code'));
    assert.match(document.getText(), /\n@code \{\n[ \t]*\n\}\s*$/);

    await setSource(original.replace('<h1>Compteur</h1>', '<sec'));
    await suggest(at('<', true), 'section', '<');
    const tag = await suggest(at('<sec', true), 'section');
    await apply(tag);
    assert(document.getText().includes('<section'));

    await setSource(original.replace('<h1>Compteur</h1>', '<input >'));
    await suggest(at('<input ', true), 'type', ' ');
    await suggest(at('<input ', true), 'data-vr-focus', ' ');
    await suggest(at('<input ', true), '@bind', ' ');
    await suggest(at('<input ', true), '@bind:input', ' ');
    await suggest(at('<input ', true), '@bind:after', ' ');
    await setSource(original.replace('<h1>Compteur</h1>', '<select @bi'));
    await suggest(at('select @bi', true), '@bind');
    await setSource(original.replace('<h1>Compteur</h1>', '<textarea @bi'));
    await suggest(at('textarea @bi', true), '@bind:input');
    await setSource(original.replace('<h1>Compteur</h1>', '<button data-vr-'));
    await suggest(at('button data-vr-', true), 'data-vr-event');
    await suggest(at('button data-vr-', true), 'data-vr-payload');
    await setSource(original.replace('<h1>Compteur</h1>', '<button @on'));
    await suggest(at('button @on', true), '@onclick');
    await setSource(original.replace('<h1>Compteur</h1>', '<form @on'));
    await suggest(at('form @on', true), '@onsubmit');
    await setSource('@component Items\n@sta\n\n<ul></ul>\n');
    await suggest(at('@sta', true), '@state');
    await setSource('@component Items\n\n@i\n');
    await suggest(at('@i', true), '@if');
    await setSource('@component Items\n\n@el\n');
    await suggest(at('@el', true), '@else');
    await setSource('@component Items\n\n@end\n');
    await suggest(at('@end', true), '@endif');
    await setSource('@component Items\n@state items v1\n\n<ul>\n    @fore\n</ul>\n');
    await suggest(at('@fore', true), '@foreach');
    await setSource('@component Items\n@state items v1\n\n<ul>\n    @foreach item in\n    <li><sec\n</ul>\n');
    await suggest(at('<sec', true), 'section');
    await setSource('@component FilteredItems\n@state items v1\n\n<input type="text" @bind:input="filter">\n<ul>\n@foreach item in items\n    <li>{{ item.text }}</li>\n@endforeach\n</ul>\n@code {\n    private string filter = "";\n}\n');
    await diagnostics();
    await setSource(original.replace('<h1>Compteur</h1>', '<p>&am</p>'));
    await suggest(at('&am', true), '&amp;', '&');
    await setSource(original.replace('<h1>Compteur</h1>', '<input type="">'));
    await suggest(at('type="', true), 'checkbox', '"');
    await setSource(original.replace('<h1>Compteur</h1>', '<form>\n</'));
    await apply(await suggest(at('\n</', true), '/form', '/'));
    assert(document.getText().includes('</form>'));
    await setSource(original.replace('{{ count.to_string () }}', '{{ count.to_string ()')
        .replace('<p><a', '<section><a'));
    await suggest(at('<section', true), 'section');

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
        await setSource('@component Items\n@state items v1\n\n<ul>\n    @foreach item in items\n' +
            '    <li>{{ item.te }}</li>\n</ul>\n');
        await suggest(at('item.te', true), 'text');
        await setSource(method + '{}\n}\n');
        const afterBrace = await vscode.commands.executeCommand(
            'vscode.executeCompletionItemProvider', document.uri, at('do_something () {', true), '{',
        );
        assert(!afterBrace.items.some(item => item.kind !== vscode.CompletionItemKind.Text),
            'Typing { in Vala must not trigger symbol suggestions');

        await setSource(original.replace('count.to_string ()', '"é😀" + count.ab'));
        const expression = await suggest(at('"é😀" + count.ab', true), 'abs');
        await apply(expression);
        assert(document.getText().includes('{{ "é😀" + count.abs () }}'));

        await setSource(original.replace('count++;', 'count = count.ab;'));
        const member = await suggest(at('count.ab', true), 'abs');
        await apply(member);
        assert(document.getText().includes('count = count.abs ();'));

        await setSource(original.replace('InteractiveServer', 'Inte')
            .replace('count++;', 'count = count.ab;').replace(/\n\}\s*$/, ''));
        await suggest(at('count.ab', true), 'abs');

        await setSource(original.replace('{{ count.to_string () }}', '{{ count.ab'));
        await apply(await suggest(at('{{ count.ab', true), 'abs'));
        assert(document.getText().includes('{{ count.abs ()</output>'));

        await setSource(original.replace('{{ count.to_string () }}',
            '{{ count.ab</output>\n<output>{{ count.to_st }}'));
        await suggest(at('{{ count.to_st', true), 'to_string', '.');

        await setSource(original.replace('count++;', '// count.ab'));
        const comment = await vscode.commands.executeCommand(
            'vscode.executeCompletionItemProvider', document.uri, at('// count.ab', true), '.',
        );
        assert(!comment.items.some(item => item.label === 'abs'));
    } else {
        await setSource(original.replace('count++;', 'count = count.ab;'));
        const result = await vscode.commands.executeCommand(
            'vscode.executeCompletionItemProvider', document.uri, at('count.ab', true), '.',
        );
        assert(!result.items.some(item => item.kind === vscode.CompletionItemKind.Method));
    }
    const helperUri = vscode.Uri.joinPath(root, 'helper.vala');
    writeFileSync(helperUri.fsPath,
        'public class ProjectBadge : GLib.Object {\n    public string badge_text () { return "ok"; }\n}\n' +
        'string project_label () { return ""; }\n');
    const config = vscode.workspace.getConfiguration('valaReborn', document);
    await config.update('valaPackages', ['json-glib-1.0'], vscode.ConfigurationTarget.Workspace);
    await setSource('@component CounterPage\n\n<p>{{ label () }}</p>\n' +
        '@code {\n    string label () {\n        var parser = new Json.Parser ();\n' +
        '        return parser.get_root () == null ? project_label () : "";\n    }\n}\n');
    await diagnostics('project_label', 'valac', 'does not exist');
    await config.update('diagnosticSources', ['helper.vala', 'pages/counter.vr'], vscode.ConfigurationTarget.Workspace);
    await diagnostics();

    if (process.env.VR_TEST_VLS) {
        await setSource('@component CounterPage\n\n<p>{{ badge.ba</p>\n' +
            '@code {\n    private ProjectBadge badge = new ProjectBadge ();\n');
        await suggest(at('badge.ba', true), 'badge_text', '.');
        await setSource('@component CounterPage\n\n<p>{{ label () }}</p>\n' +
            '@code {\n    string label () {\n        var parser = new Json.Parser ();\n' +
            '        return parser.get_root () == null ? project_label () : "";\n    }\n}\n');
        await diagnostics();
    }

    const helper = await vscode.workspace.openTextDocument(helperUri);
    const helperEditor = await vscode.window.showTextDocument(helper);
    const nameStart = helper.getText().indexOf('project_label');
    assert(await helperEditor.edit(edit => edit.replace(new vscode.Range(
        helper.positionAt(nameStart), helper.positionAt(nameStart + 'project_label'.length),
    ), 'renamed_label')));
    assert(await helper.save());
    await diagnostics('project_label', 'valac', 'does not exist');
    assert(document.isDirty);
    console.log(`VSCodium: VSIX, mode de rendu, HTML, diagnostics .vr/Vala${process.env.VR_TEST_VLS
        ? ', complétion VLS dans @code et interpolation' : ''}.`);
    writeFileSync(process.env.VR_TEST_PASSED, 'ok\n');
}

module.exports = { run };
