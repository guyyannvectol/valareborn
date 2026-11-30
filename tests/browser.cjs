const assert = require("node:assert/strict");
const { chromium } = require("playwright-core");

const [demo, exported] = process.argv.slice(2);
assert(demo && exported, "Usage : node tests/browser.cjs URL_DEMO URL_EXPORT");

const sample = 'Été : 東京 🌱 <img src=x onerror="window.vrInjected=1"> &amp;';
const mode = name => `[data-vr-mode="${name}"] > [data-vr-view]`;
const label = "input[name=vr-payload]";
const at = (base, path) => new URL(path, base).href;

async function add(view, text) {
    await view.locator(label).fill(text);
    await view.locator(label).press("Enter");
    await view.locator("li span").getByText(text, { exact: true }).waitFor();
    assert.equal(await view.locator("img").count(), 0);
}

async function increment(view) {
    await view.getByRole("button", { name: "Incrémenter" }).click();
    await view.locator("output").getByText("1", { exact: true }).waitFor();
}

function renderFrames(page) {
    const frames = [];
    page.on("websocket", socket => {
        if (new URL(socket.url()).pathname === "/_vr/socket")
            socket.on("framesent", ({ payload }) => frames.push(payload));
    });
    return frames;
}

async function hosted(browser) {
    const context = await browser.newContext({ serviceWorkers: "block" });
    try {
        const page = await context.newPage();
        const frames = renderFrames(page);
        // Hold the first module fetch so Auto must choose the server on this mount.
        let release;
        const moduleGate = new Promise(resolve => { release = resolve; });
        const modulePath = "**/_vr/local_list.wasm?*";
        await page.route(modulePath, async route => {
            await moduleGate;
            await route.continue();
        });
        const url = at(demo, "/listes/");
        const server = page.locator(mode("server"));
        const wasm = page.locator(mode("wasm"));
        const auto = page.locator(mode("auto"));
        try {
            await page.goto(url);
            await add(auto, sample);
        } finally {
            release();
        }
        await page.waitForFunction(async () => {
            const url = document.querySelector('[data-vr-mode="auto"]').dataset.vrModule;
            return Boolean(await caches.match(url));
        });
        await add(auto, "Auto à chaud, même montage");
        const autoId = await auto.locator("..").getAttribute("data-vr-component");
        assert.equal(frames.filter(frame => frame.startsWith(`${autoId}:1:`)).length, 2);
        await add(server, sample);
        await add(wasm, sample);
        await auto.getByRole("button", { name: "Supprimer" }).first().click();
        await auto.locator("li span").getByText(sample, { exact: true }).waitFor({ state: "detached" });
        assert.equal(await server.locator("li").count(), 1);
        assert.equal(await wasm.locator("li").count(), 1);
        assert.equal(await page.evaluate(() => window.vrInjected), undefined);

        await page.unroute(modulePath);
        await page.reload();
        frames.length = 0;
        await add(auto, "Auto remonté");
        assert(!frames.some(frame => frame.startsWith(`${autoId}:`)));
        await auto.getByRole("button", { name: "Supprimer" }).click();
        await auto.locator("li").waitFor({ state: "detached" });

        await page.goto(at(demo, "/"));
        await increment(page.locator("[data-vr-mode=server] > [data-vr-view]:has(output)"));
        await Promise.all([page.waitForURL("**/mix/"), page.getByRole("link", { name: "Modes mixtes" }).click()]);
        for (const host of ["server", "wasm", "auto"]) await increment(page.locator(mode(host)));
        await page.goto(at(demo, "/sans-prerendu/"));
        await increment(page.locator(mode("server")));

        const project = await page.goto(at(demo, "/demo/projets/boreal/"));
        assert(project.ok());
        assert.match(project.headers()["x-request-id"], /^[0-9a-f-]{36}$/);
        await page.getByRole("heading", { name: "Projet boreal" }).waitFor();
        await page.evaluate(() => { window.vrNavigationTest = true; });
        await page.getByRole("link", { name: "Projet Atlas" }).click();
        await page.waitForURL("**/demo/projets/atlas/");
        await page.getByRole("heading", { name: "Projet atlas" }).waitFor();
        assert.equal(await page.evaluate(() => window.vrNavigationTest), true);

        const json = await context.request.get(at(demo, "/api/demo/projets/atlas/"));
        assert(json.ok());
        assert.match(json.headers()["x-request-id"], /^[0-9a-f-]{36}$/);
        assert.deepEqual(await json.json(), { id: "atlas", active: true });
        assert.equal((await context.request.get(at(demo, "/api/demo/projets/absent/"))).status(), 404);
    } finally {
        await context.close();
    }
}

async function offline(browser) {
    const context = await browser.newContext();
    try {
        const page = await context.newPage();
        let renderSockets = 0;
        page.on("websocket", socket => {
            if (new URL(socket.url()).pathname === "/_vr/socket") renderSockets++;
        });
        const url = at(exported, "/offline/");
        const response = await page.goto(url);
        assert(response.ok());
        const html = await response.text();
        assert.match(html, /data-vr-initial-text="[^"]+"[^>]*><div data-vr-view><\/div>/);
        const lists = page.locator("[data-vr-initial-text] > [data-vr-view]");
        const first = lists.nth(0);
        const second = lists.nth(1);
        await second.getByText("Déjà : 東京 🌱", { exact: true }).waitFor();
        await add(first, sample);
        assert.equal(await second.locator("li").count(), 1);
        await page.waitForFunction(() => !!navigator.serviceWorker.controller);

        // Remove the runtime cache so both binaries must come from the service worker precache.
        await page.evaluate(() => caches.delete("valareborn-wasm-v1"));
        assert(await page.evaluate(async () => {
            const modules = Array.from(document.querySelectorAll("[data-vr-module]"),
                element => element.dataset.vrModule);
            return (await Promise.all(modules.map(url => caches.match(url)))).every(Boolean);
        }));
        await context.setOffline(true);
        assert((await page.reload()).fromServiceWorker());
        await increment(page.locator("output").locator(".."));
        assert.equal(await first.locator("li").count(), 0);
        await second.getByText("Déjà : 東京 🌱", { exact: true }).waitFor();
        await add(first, sample);
        await add(second, "Deuxième : 🌍");
        await first.getByRole("button", { name: "Supprimer" }).click();
        await first.locator("li").waitFor({ state: "detached" });
        assert.equal(await second.locator("li").count(), 2);
        assert.equal(renderSockets, 0);
    } finally {
        await context.close();
    }
}

(async () => {
    const browser = await chromium.launch();
    try {
        await hosted(browser);
        await offline(browser);
        console.log("Chromium : SSR dynamique, serveur, WebAssembly, Auto, export et hors ligne validés.");
    } finally {
        await browser.close();
    }
})().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
