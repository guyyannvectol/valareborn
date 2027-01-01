const assert = require('node:assert/strict');
const { existsSync } = require('node:fs');
const { ValaCompletion } = require('../vala.cjs');

async function check(executable, stop) {
    const client = new ValaCompletion(executable, { append() {}, appendLine() {} });
    stop(client);
    assert.equal(await client.ready, false);
    client.dispose();
    assert.equal(existsSync(client.directory), false);
}

(async () => {
    await check('/nonexistent/vala-language-server', () => {});
    await check(process.execPath, client => client.dispose());
    await check(process.execPath, client => client.process.stdin.destroy());
})();
