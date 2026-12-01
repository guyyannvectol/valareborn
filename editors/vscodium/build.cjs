const { execFileSync } = require('node:child_process');
const { copyFileSync, mkdirSync, writeFileSync } = require('node:fs');
const { join } = require('node:path');
const esbuild = require('esbuild');

const dist = join(__dirname, 'dist');
mkdirSync(dist, { recursive: true });
copyFileSync(join(__dirname, '../../tools/pages.py'), join(dist, 'pages.py'));
copyFileSync(join(__dirname, 'page_bridge.py'), join(dist, 'page_bridge.py'));
const metadata = execFileSync('python3', ['-B', join(dist, 'page_bridge.py'), '--metadata']);
writeFileSync(join(dist, 'metadata.json'), metadata);
esbuild.buildSync({
    entryPoints: [join(__dirname, 'extension.cjs')],
    outfile: join(dist, 'extension.cjs'),
    bundle: true,
    platform: 'node',
    mainFields: ['module', 'main'],
    target: 'node18',
    external: ['vscode'],
});
