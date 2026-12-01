const { execFileSync } = require('node:child_process');
const { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join, resolve } = require('node:path');
const { runTests } = require('@vscode/test-electron');

async function main() {
    if (!process.argv[2]) {
        throw new Error('Usage: npm run test:codium -- /path/to/extension.vsix');
    }
    const codium = process.env.CODIUM || '/usr/bin/codium';
    const root = mkdtempSync(join(tmpdir(), 'valareborn-codium-test-'));
    try {
        const project = join(root, 'project');
        const driver = join(root, 'driver');
        const passed = join(root, 'passed');
        const user = join(root, 'data', 'User');
        mkdirSync(user, { recursive: true });
        if (!process.env.VR_TEST_VLS) {
            writeFileSync(join(user, 'settings.json'), JSON.stringify({
                'valaReborn.valaLanguageServerPath': join(root, 'missing-vala-language-server'),
            }));
        }
        mkdirSync(driver);
        writeFileSync(join(driver, 'package.json'), JSON.stringify({
            name: 'valareborn-test-driver', publisher: 'local', version: '0.0.0',
            engines: { vscode: '^1.85.0' },
        }));
        const profile = ['--user-data-dir', join(root, 'data'), '--extensions-dir', join(root, 'extensions')];
        execFileSync('valareborn', ['new', project], { stdio: 'inherit' });
        execFileSync(codium, [...profile, '--install-extension', resolve(process.argv[2])], { stdio: 'inherit' });
        const platform = process.env.WAYLAND_DISPLAY ? ['--ozone-platform=wayland'] : [];
        await runTests({
            vscodeExecutablePath: process.env.CODIUM_EXECUTABLE || '/usr/share/codium/codium',
            extensionDevelopmentPath: driver,
            extensionTestsPath: join(__dirname, 'codium.cjs'),
            launchArgs: [project, ...profile, ...platform, '--skip-welcome', '--skip-release-notes',
                '--disable-workspace-trust', '--disable-gpu'],
            extensionTestsEnv: { VR_TEST_VLS: process.env.VR_TEST_VLS || '', VR_TEST_PASSED: passed },
        });
        if (!existsSync(passed)) {
            throw new Error('VSCodium exited before the installed extension tests ran');
        }
        for (const directory of ['build', 'subprojects']) {
            if (existsSync(join(project, directory))) {
                throw new Error(`The editor created an unexpected ${directory}/`);
            }
        }
    } finally {
        rmSync(root, { recursive: true, force: true });
    }
}

main().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
