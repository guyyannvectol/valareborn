const assert = require("node:assert/strict");
const { readFile, writeFile } = require("node:fs/promises");
const { resolve } = require("node:path");
const { chromium } = require("playwright-core");

const [demo, exported, dev, listFile] = process.argv.slice(2);
assert(demo && exported && Boolean(dev) === Boolean(listFile),
    "Usage : node tests/browser.cjs URL_DEMO URL_EXPORT [URL_DEV FICHIER_LISTE_VR]");

const sample = 'Été : 東京 🌱 <img src=x onerror="window.vrInjected=1"> &amp;';
const listSample = `${sample} \u0080 \u0085 \u009f`;
const listPath = "/liste-declarative/";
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

async function rejectListEvents(view, text) {
    const row = view.locator("li").filter({ hasText: text });
    const remove = row.getByRole("button", { name: "Supprimer" });
    const keep = view.locator("li").filter({ hasText: "À conserver" })
        .getByRole("button", { name: "Supprimer" });
    const id = await remove.getAttribute("data-vr-payload");
    const keptId = await keep.getAttribute("data-vr-payload");
    assert(id && keptId && id !== keptId);
    await view.evaluate((element, invalidValues) => {
        const form = element.querySelector("form");
        const field = form.elements.namedItem("vr-payload");
        for (const value of invalidValues) {
            field.value = value;
            form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }));
        }
    }, ["", "   ", "avec\tune tabulation", "🌱".repeat(200)]);
    await remove.evaluate((button, id) => {
        for (const value of ["", `${id}invalide`, "999999"]) {
            button.dataset.vrPayload = value;
            button.click();
        }
        button.dataset.vrPayload = id;
    }, id);

    // On the server events are processed in order over the socket. The valid
    // addition is also a barrier for the rejected events on the browser host.
    await add(view, "Témoin après les événements rejetés");
    assert.deepEqual(await view.locator("li span").allTextContents(), [
        text, "À conserver", "Témoin après les événements rejetés",
    ]);
    assert.equal(await remove.getAttribute("data-vr-payload"), id);
    await remove.click();
    await row.waitFor({ state: "detached" });
    assert.equal(await keep.getAttribute("data-vr-payload"), keptId);
    assert.deepEqual(await view.locator("li span").allTextContents(), [
        "À conserver", "Témoin après les événements rejetés",
    ]);
}

async function declarativeList(browser) {
    const context = await browser.newContext({ serviceWorkers: "block" });
    const visitor = await browser.newContext({ serviceWorkers: "block" });
    try {
        const page = await context.newPage();
        const frames = renderFrames(page);
        const url = at(demo, listPath);
        const server = page.locator(mode("server")).first();
        const wasm = page.locator(mode("wasm")).first();
        const sibling = page.locator(mode("wasm")).nth(1);
        const auto = page.locator(mode("auto"));
        let release;
        const gate = new Promise(resolve => { release = resolve; });
        const modulePath = "**/_vr/pages/*.wasm?*";
        await page.route(modulePath, async route => {
            await gate;
            await route.continue();
        });
        let autoId;
        try {
            assert((await page.goto(url)).ok());
            autoId = await auto.locator("..").getAttribute("data-vr-component");
            await add(auto, listSample);
            assert(frames.some(frame => frame.startsWith(`${autoId}:`) && frame.endsWith(listSample)));
        } finally {
            release();
        }
        await page.waitForFunction(async () => {
            const { vrModule } = document.querySelector("[data-vr-mode=auto]").dataset;
            return Boolean(await caches.match(vrModule));
        });
        const moduleUrl = await wasm.locator("..").getAttribute("data-vr-module");
        assert.match(moduleUrl, /^\/_vr\/pages\/.+\.wasm\?/);
        const module = await context.request.get(at(demo, moduleUrl));
        assert(module.ok());
        assert.match(module.headers()["content-type"], /^application\/wasm\b/);
        assert.deepEqual(WebAssembly.Module.imports(await WebAssembly.compile(await module.body())), []);
        await add(auto, "À conserver");
        assert(frames.some(frame => frame.startsWith(`${autoId}:`) && frame.endsWith("À conserver")));

        for (const view of [server, wasm]) {
            await add(view, listSample);
            await add(view, "À conserver");
            assert.equal(await view.innerHTML(), await auto.innerHTML());
        }
        assert.equal(await sibling.locator("li").count(), 0);
        await add(sibling, "Autre instance WebAssembly");
        const duplicates = sibling.getByRole("button", { name: "Supprimer" });
        const firstId = await duplicates.getAttribute("data-vr-payload");
        await sibling.locator(label).fill("Autre instance WebAssembly");
        await sibling.locator(label).press("Enter");
        await duplicates.nth(1).waitFor();
        assert.notEqual(await duplicates.nth(1).getAttribute("data-vr-payload"), firstId);
        await duplicates.nth(1).click();
        await duplicates.nth(1).waitFor({ state: "detached" });
        assert.equal(await duplicates.getAttribute("data-vr-payload"), firstId);

        const other = await visitor.newPage();
        assert((await other.goto(url)).ok());
        const otherViews = ["server", "wasm", "auto"].map(host => other.locator(mode(host)).first());
        for (const view of otherViews) {
            await add(view, "Autre visiteur");
            assert.deepEqual(await view.locator("li span").allTextContents(), ["Autre visiteur"]);
        }

        for (const view of [server, wasm, auto]) await rejectListEvents(view, listSample);
        assert.deepEqual(await sibling.locator("li span").allTextContents(), ["Autre instance WebAssembly"]);
        for (const view of otherViews)
            assert.deepEqual(await view.locator("li span").allTextContents(), ["Autre visiteur"]);
        assert.equal(await page.evaluate(() => window.vrInjected), undefined);

        await page.unroute(modulePath);
        assert((await page.reload()).ok());
        frames.length = 0;
        autoId = await auto.locator("..").getAttribute("data-vr-component");
        assert.equal(await auto.locator("li").count(), 0);
        await add(auto, listSample);
        await add(auto, "À conserver");
        await rejectListEvents(auto, listSample);
        assert(!frames.some(frame => frame.startsWith(`${autoId}:`)));

        await page.route("**/_demo/element.txt", route => route.fulfill({
            contentType: "text/plain; charset=utf-8", body: "x".repeat(4097),
        }));
        await wasm.getByRole("button", { name: "Importer un exemple" }).click();
        await wasm.locator("button[data-vr-fetch-state=error]").waitFor();
        assert.deepEqual(await wasm.locator("li span").allTextContents(), []);
        await page.unroute("**/_demo/element.txt");
        for (const view of [server, wasm, auto]) {
            await view.getByRole("button", { name: "Importer un exemple" }).click();
            await view.getByText("Exemple chargé", { exact: true }).waitFor();
        }
        assert(!frames.some(frame => frame.startsWith(`${autoId}:`)));

        assert((await page.goto(at(demo, `${listPath}auto/`))).ok());
        await add(auto, "Route enregistrée depuis la page .vr");
    } finally {
        await Promise.all([visitor.close(), context.close()]);
    }
}

async function reloadDeclarativeList(browser) {
    const page = await browser.newPage({ serviceWorkers: "block" });
    const renderEvents = renderFrames(page);
    const cssFile = resolve(__dirname, "../web/style.css");
    const [original, css] = await Promise.all([
        readFile(listFile, "utf8"), readFile(cssFile, "utf8"),
    ]);
    try {
        assert((await page.goto(at(dev, listPath))).ok());
        const server = page.locator(mode("server")).first();
        const wasm = page.locator(mode("wasm")).first();
        const sibling = page.locator(mode("wasm")).nth(1);
        const auto = page.locator(mode("auto"));
        await add(server, "État serveur");
        await add(auto, "Auto initial côté serveur");
        const autoId = await auto.locator("..").getAttribute("data-vr-component");
        assert(renderEvents.some(frame => frame.startsWith(`${autoId}:`) &&
            frame.endsWith("Auto initial côté serveur")));
        await add(wasm, listSample);
        await add(sibling, "Autre instance WebAssembly");

        const revision = await page.locator("meta[name=vr-dev]").getAttribute("content");
        const documentStart = await page.evaluate(() => performance.timeOrigin);
        const property = "--vr-css-reload-check";
        const draft = sibling.locator(label);
        await draft.fill("Brouillon non soumis");
        await writeFile(cssFile, `${css}\n:root { ${property}: ready; }\n`);
        await page.waitForFunction(name =>
            getComputedStyle(document.documentElement).getPropertyValue(name).trim() === "ready",
        property);
        assert.equal(await page.evaluate(() => performance.timeOrigin), documentStart);
        assert.equal(await server.locator("li").count(), 1);
        assert.equal(await wasm.locator("li").count(), 1);
        assert.equal(await auto.locator("li").count(), 1);
        assert.equal(await draft.inputValue(), "Brouillon non soumis");

        const marker = "Rendu rechargé depuis le fichier .vr";
        const changedLogic = original.replace("text.length > 512", "text.length > 256");
        assert.notEqual(changedLogic, original);
        const changed = changedLogic.replace(/^@code/m, `<p>${marker}</p>\n\n@code`)
            .replace("private bool add_item (string text) {", `private bool add_item (string text) {
        if (text == "État non conforme") {
            items[0].id = " ";
            return true;
        }
        if (text == "Transition refusée") {
            items[0].text = "Modification partielle";
            return false;
        }`);
        assert.notEqual(changed, changedLogic);
        await writeFile(listFile, original.replace(/^@component.*$/m, "@component invalide"));
        await page.locator("#vr-dev-error").waitFor();
        assert.equal(await page.locator("meta[name=vr-dev]").getAttribute("content"), revision);
        assert.equal(await server.locator("li").count(), 1);
        assert((await page.request.get(at(dev, listPath))).ok());
        await add(server, "Ancien serveur actif");
        await add(wasm, "Dernière version valide");

        await writeFile(listFile, changed);
        await wasm.getByText(marker, { exact: true }).waitFor();
        await wasm.locator("li span").getByText(listSample, { exact: true }).waitFor();
        await sibling.getByText("Autre instance WebAssembly", { exact: true }).waitFor();
        await page.locator("#vr-dev-error").waitFor({ state: "detached" });
        assert.notEqual(await page.locator("meta[name=vr-dev]").getAttribute("content"), revision);
        assert.deepEqual(await wasm.locator("li span").allTextContents(), [listSample, "Dernière version valide"]);
        assert.deepEqual(await sibling.locator("li span").allTextContents(), ["Autre instance WebAssembly"]);
        assert.equal(await draft.inputValue(), "");
        assert.equal(await server.locator("li").count(), 0);
        assert.equal(await auto.locator("li").count(), 0);

        for (const view of [server, wasm]) {
            const before = await view.locator("li span").allTextContents();
            await view.locator(label).fill("é".repeat(140));
            await view.locator(label).press("Enter");
            await add(view, "Logique Vala rechargée");
            const ids = await view.locator("button[data-vr-payload]").evaluateAll(
                buttons => buttons.map(button => button.dataset.vrPayload));
            for (const text of ["État non conforme", "Transition refusée"]) {
                await view.locator(label).fill(text);
                await view.locator(label).press("Enter");
            }
            await add(view, "État conservé après rejet");
            assert.deepEqual(await view.locator("li span").allTextContents(),
                [...before, "Logique Vala rechargée", "État conservé après rejet"]);
            assert.deepEqual(await view.locator("button[data-vr-payload]").evaluateAll(
                buttons => buttons.slice(0, -1).map(button => button.dataset.vrPayload)), ids);
        }

        const nextSchema = changed.replace(/^@state items v1$/m, "@state items v2");
        assert.notEqual(nextSchema, changed);
        const compatibleRevision = await page.locator("meta[name=vr-dev]").getAttribute("content");
        await writeFile(listFile, nextSchema);
        await page.waitForFunction(previous =>
            document.querySelector("meta[name=vr-dev]").content !== previous, compatibleRevision);
        for (const view of [wasm, sibling]) {
            await add(view, "Nouvel état");
            assert.deepEqual(await view.locator("li span").allTextContents(), ["Nouvel état"]);
        }
        console.log("Chromium : CSS sans remontage, dernière version valide, restauration WebAssembly compatible et réinitialisation serveur ou après changement de schéma.");
    } finally {
        await Promise.all([writeFile(listFile, original), writeFile(cssFile, css), page.close()]);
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

async function keyedLines(browser) {
    const context = await browser.newContext({ serviceWorkers: "block" });
    try {
        const page = await context.newPage();
        assert((await page.goto(at(demo, "/lignes/"))).ok());
        const lineKeys = () => page.locator("[data-vr-key]").evaluateAll(
            elements => elements.map(element => element.dataset.vrKey));
        assert.deepEqual(await lineKeys(), ["carnets", "stylos"]);

        const carnets = page.locator('[data-vr-key="carnets"]');
        const stylos = page.locator('[data-vr-key="stylos"]');
        await carnets.getByRole("button", { name: "Emballer" }).click();
        await carnets.locator("output").getByText("1 / 3", { exact: true }).waitFor();
        await carnets.getByRole("button", { name: "Emballer" }).click();
        await carnets.locator("output").getByText("2 / 3", { exact: true }).waitFor();
        await stylos.getByRole("button", { name: "Emballer" }).click();
        await stylos.locator("output").getByText("1 / 2", { exact: true }).waitFor();
        await page.locator('[data-vr-component="1"] > [data-vr-view] output')
            .getByText("3 / 5 — En cours", { exact: true }).waitFor();

        // Store DOM identity and a browser-only input draft on "stylos" before mutations.
        await stylos.getByLabel("Note Stylos").fill("fragile");
        await page.evaluate(() => {
            window.__stylosNode = document.querySelector('[data-vr-key="stylos"]');
            window.__carnetsNode = document.querySelector('[data-vr-key="carnets"]');
        });

        // 1. Insert "classeurs" at head: existing lines keep state, DOM identity and input draft.
        await page.getByRole("button", { name: "Ajouter en tête" }).click();
        await page.locator('[data-vr-key="classeurs"]').waitFor();
        assert.deepEqual(await lineKeys(), ["classeurs", "carnets", "stylos"]);
        assert.equal(await page.locator('[data-vr-key="classeurs"] output').textContent(), "0 / 4");
        assert.equal(await carnets.locator("output").textContent(), "2 / 3");
        assert.equal(await stylos.locator("output").textContent(), "1 / 2");
        assert.equal(await stylos.getByLabel("Note Stylos").inputValue(), "fragile");
        assert.equal(await page.evaluate(() =>
            document.querySelector('[data-vr-key="stylos"]') === window.__stylosNode
            && document.querySelector('[data-vr-key="carnets"]') === window.__carnetsNode), true);

        // 2. Permute (reverse): order changes without remounting or transferring state.
        await page.getByRole("button", { name: "Inverser l’ordre" }).click();
        await page.waitForFunction(() =>
            Array.from(document.querySelectorAll("[data-vr-key]"), el => el.dataset.vrKey).join(",")
            === "stylos,carnets,classeurs");
        assert.equal(await stylos.locator("output").textContent(), "1 / 2");
        assert.equal(await carnets.locator("output").textContent(), "2 / 3");
        assert.equal(await page.locator('[data-vr-key="classeurs"] output').textContent(), "0 / 4");
        assert.equal(await stylos.getByLabel("Note Stylos").inputValue(), "fragile");
        assert.equal(await page.evaluate(() =>
            document.querySelector('[data-vr-key="stylos"]') === window.__stylosNode
            && document.querySelector('[data-vr-key="carnets"]') === window.__carnetsNode), true);

        // 3. Update target parameter on "stylos" via Mount.keyed updater without remounting.
        await page.getByRole("button", { name: "Augmenter l’objectif" }).click();
        await stylos.locator("output").getByText("1 / 4", { exact: true }).waitFor();
        assert.equal(await page.evaluate(() =>
            document.querySelector('[data-vr-key="stylos"]') === window.__stylosNode), true);

        // 4. Remove first line ("stylos"): "carnets" and "classeurs" keep their exact state and nodes.
        await page.getByRole("button", { name: "Retirer la première" }).click();
        await stylos.waitFor({ state: "detached" });
        assert.deepEqual(await lineKeys(), ["carnets", "classeurs"]);
        assert.equal(await carnets.locator("output").textContent(), "2 / 3");
        assert.equal(await page.locator('[data-vr-key="classeurs"] output').textContent(), "0 / 4");
        await page.locator('[data-vr-component="1"] > [data-vr-view] output')
            .getByText("2 / 7 — En cours", { exact: true }).waitFor();
        assert.equal(await page.evaluate(() =>
            document.querySelector('[data-vr-key="carnets"]') === window.__carnetsNode), true);

        // Newly inserted "classeurs" is fully interactive on the same circuit.
        await page.locator('[data-vr-key="classeurs"]').getByRole("button", { name: "Emballer" }).click();
        await page.locator('[data-vr-key="classeurs"] output').getByText("1 / 4", { exact: true }).waitFor();
        await page.locator('[data-vr-component="1"] > [data-vr-view] output')
            .getByText("3 / 7 — En cours", { exact: true }).waitFor();
    } finally {
        await context.close();
    }
}

async function preparationParity(browser) {
    const context = await browser.newContext({ serviceWorkers: "block" });
    try {
        const page = await context.newPage();
        assert((await page.goto(at(demo, "/preparation-parite/"))).ok());
        const views = ["server", "wasm", "auto"].map(host => page.locator(mode(host)));
        for (const view of views) {
            await view.locator("output").getByText("0 / 3 — En cours", { exact: true }).waitFor();
            await view.getByRole("button", { name: "Retirer un carnet" }).click();
            await view.getByRole("button", { name: "Emballer un carnet" }).click();
            await view.locator("output").getByText("1 / 3 — En cours", { exact: true }).waitFor();
            await view.getByRole("button", { name: "Emballer un carnet" }).click();
            await view.getByRole("button", { name: "Emballer un carnet" }).click();
            await view.locator("output").getByText("3 / 3 — Prête", { exact: true }).waitFor();
            await view.getByRole("button", { name: "Emballer un carnet" }).click();
            await view.getByRole("button", { name: "Retirer un carnet" }).click();
            await view.locator("output").getByText("2 / 3 — En cours", { exact: true }).waitFor();
            await view.locator('input[type="text"]').fill("Note <parité> 🌱");
            await view.locator("[data-vr-note]").getByText("Note <parité> 🌱", { exact: true }).waitFor();
            await view.locator("select").selectOption("express");
            await view.locator("[data-vr-priority]").getByText("express", { exact: true }).waitFor();
            await view.locator("textarea").fill("Ligne 1\nLigne 2");
            await view.locator("[data-vr-details]").getByText("Ligne 1\nLigne 2", { exact: true }).waitFor();
            await view.locator("[data-vr-progress]").waitFor();
            await view.locator("[data-vr-remaining]").waitFor();
            await view.locator("[data-vr-dispatch-badge]").waitFor();
            await view.locator("[data-vr-expedite]").waitFor();
            await view.locator('input[type="number"]').fill("2");
            await view.locator("output").getByText("2 / 2 — Prête", { exact: true }).waitFor();
            await view.locator("[data-vr-expedite]").waitFor({ state: "detached" });
        }
        const [serverHtml, wasmHtml, autoHtml] = await Promise.all(views.map(view => view.innerHTML()));
        assert.equal(wasmHtml, serverHtml);
        assert.equal(autoHtml, serverHtml);
        assert((await page.goto(at(demo, "/liste-parite/"))).ok());
        for (const view of views) {
            await add(view, "Carnet bleu");
            await view.locator('input[data-vr-focus="vr-bind-filter"]').fill("bleu");
            await view.locator("[data-vr-filtered]").waitFor();
        }
        const lists = await Promise.all(views.map(view => view.innerHTML()));
        assert.equal(lists[1], lists[0]);
        assert.equal(lists[2], lists[0]);
    } finally {
        await context.close();
    }
}

async function asyncBindingForm(browser) {
    const context = await browser.newContext({ serviceWorkers: "block" });
    try {
        const page = await context.newPage();
        assert((await page.goto(at(demo, "/formulaire-interactif/"))).ok());
        // Wait for on_mount_async to finish and sync initial select value ("express").
        const titleInput = page.locator('input[name="title"]');
        await titleInput.waitFor();
        assert.equal(await page.locator('select[name="priority"]').inputValue(), "express");

        // Live validation on input with focus preserved.
        await titleInput.fill("   ");
        await page.locator('[data-vr-error="title"]').waitFor();
        await titleInput.fill("Commande Sud");
        await page.locator('[data-vr-error="title"]').waitFor({ state: "detached" });

        // Quantity validation on change.
        const quantityInput = page.locator('input[name="quantity"]');
        await quantityInput.fill("0");
        await quantityInput.dispatchEvent("change");
        await page.locator('[data-vr-error="quantity"]').waitFor();
        await quantityInput.fill("5");
        await quantityInput.dispatchEvent("change");
        await page.locator('[data-vr-error="quantity"]').waitFor({ state: "detached" });

        // Select, checkbox, textarea and submit.
        await page.locator('select[name="priority"]').selectOption("standard");
        await page.locator('input[name="urgent"]').check();
        await page.locator('textarea[name="note"]').fill("Livrer matin");
        await page.getByRole("button", { name: "Enregistrer" }).click();
        await page.locator('[data-vr-summary="1"]').getByText("Enregistré : Commande Sud (5, standard, suivi)").waitFor();
        await page.locator("li").getByText("Commande Sud (5, standard, suivi)").waitFor();
    } finally {
        await context.close();
    }
}

async function adminGroups(browser, password) {
    const page = await browser.newPage({ viewport: { width: 320, height: 640 } });
    try {
        await page.goto(at(demo, "/admin/login/"));
        await page.locator("[name=username]").fill("admin");
        await page.locator("[name=password]").fill(password);
        await page.locator("[name=password]").press("Enter");
        await page.getByRole("link", { name: "Groupes" }).click();
        await page.getByLabel("Clé").fill("team");
        await page.keyboard.press("Tab");
        await page.keyboard.type("Preparation");
        await page.keyboard.press("Enter");
        const member = page.getByLabel("Identifiant");
        await member.fill("unknown");
        await member.press("Enter");
        await page.getByRole("alert").waitFor();
        assert.equal(await page.evaluate(() => document.activeElement.getAttribute("role")), "alert");
        assert.equal(await member.inputValue(), "unknown");
        await page.getByLabel("Libellé").fill("A".repeat(128));
        await page.getByRole("button", { name: "Renommer" }).click();
        await page.getByRole("status").waitFor();
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
        await page.getByLabel(/Retapez la clé/).fill("team");
        await page.getByRole("button", { name: "Supprimer le groupe" }).click();
        await page.getByRole("button", { name: "Créer" }).waitFor();
    } finally {
        await page.close();
    }
}

(async () => {
    const browser = await chromium.launch();
    try {
        if (process.env.VR_BROWSER_GROUP_PASSWORD)
            await adminGroups(browser, process.env.VR_BROWSER_GROUP_PASSWORD);
        await hosted(browser);
        await declarativeList(browser);
        await keyedLines(browser);
        await preparationParity(browser);
        await asyncBindingForm(browser);
        await offline(browser);
        console.log("Chromium : SSR dynamique, liste déclarative, lignes à clés stables, parité Server/WASM, formulaire @bind asynchrone, isolation, export et hors ligne validés.");
        if (dev) await reloadDeclarativeList(browser);
    } finally {
        await browser.close();
    }
})().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
