const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { readFile, writeFile } = require("node:fs/promises");
const { join } = require("node:path");
const { setTimeout: delay } = require("node:timers/promises");
const { chromium } = require("playwright-core");

const port = process.env.PORT || "8080";
const url = `http://127.0.0.1:${port}/`;
const file = "pages/home.vr";
const originalTitle = "Bienvenue dans ValaReborn";
const changedTitle = "Bonjour depuis mon-app";
const fixedTitle = "Page corrigée";
const listSource = process.argv[2];
const listModes = {
    Server: "server",
    WebAssembly: "wasm",
    Auto: "auto",
};

function expectOutput(page, value) {
    return page.locator("output").getByText(String(value), { exact: true }).waitFor();
}

async function waitForServer(server) {
    const deadline = Date.now() + 60_000;
    while (Date.now() < deadline) {
        assert.equal(server.exitCode, null, "valareborn run a quitté prématurément");
        const response = await fetch(url, { signal: AbortSignal.timeout(2000) }).catch(() => null);
        if (response?.ok) return;
        await delay(200);
    }
    throw new Error("valareborn run n’a pas démarré");
}

async function addListPages(sourcePath) {
    const source = await readFile(sourcePath, "utf8");
    const pages = [];
    const registrations = [];
    for (const [mode, host] of Object.entries(listModes)) {
        const name = `list-${host}`;
        const component = `DeclarativeList${mode}`;
        pages.push(`'${name}'`);
        registrations.push(`        ${component}.register (app);`);
        // The markup and Vala are exactly the public example, compiled via the starter's Meson rule.
        await writeFile(join("pages", `${name}.vr`), source
            .replace("@component DeclarativeList", `@component ${component}`)
            .replace('"/liste-declarative/auto/"', `"/liste-declarative/${host}/"`)
            .replace("@rendermode InteractiveAuto", `@rendermode Interactive${mode}`));
    }
    const meson = await readFile("meson.build", "utf8");
    const main = await readFile("main.vala", "utf8");
    assert(meson.includes("'counter', 'form'"));
    const match = main.match(/^([ \t]*)CounterPage\.register \(app\);\n/m);
    assert(match, "CounterPage.register (app); introuvable dans main.vala");
    const indent = match[1];
    const indented = registrations.map(line => indent + line.trimStart());
    await writeFile("meson.build", meson.replace("'counter', 'form'", `'counter', 'form', ${pages.join(", ")}`));
    await writeFile("main.vala", main.replace(match[0], line =>
        line + indented.join("\n") + "\n"));
}

async function validateLists(browser) {
    const context = await browser.newContext({ serviceWorkers: "block" });
    try {
        const page = await context.newPage();
        const frames = [];
        page.on("websocket", socket => {
            if (new URL(socket.url()).pathname === "/_vr/socket")
                socket.on("framesent", ({ payload }) => frames.push(payload));
        });
        const text = "Été 東京 🌱 <h2> &";
        async function edit(host, server) {
            const mount = page.locator(`[data-vr-mode="${host}"]`);
            const id = await mount.getAttribute("data-vr-component");
            const events = frames.length;
            const field = mount.getByRole("textbox", { name: "Élément" });
            await field.fill(text);
            await field.press("Enter");
            const row = mount.getByRole("listitem").filter({ hasText: text });
            await row.waitFor();
            assert.equal(await row.locator("span").textContent(), text);
            assert.equal(await row.getByRole("heading").count(), 0);
            await row.getByRole("button", { name: "Supprimer" }).click();
            await row.waitFor({ state: "detached" });
            assert.equal(frames.slice(events).some(frame => frame.startsWith(`${id}:`) && frame.endsWith(text)),
                server, `Hôte inattendu pour le mode ${host}`);
        }

        assert((await page.goto(new URL("/liste-declarative/server/", url).href)).ok());
        await edit("server", true);
        assert((await page.goto(new URL("/liste-declarative/wasm/", url).href)).ok());
        const modulePath = await page.locator("[data-vr-mode=wasm]").getAttribute("data-vr-module");
        assert.match(modulePath, /^\/_vr\/pages\/.+\.wasm\?/);
        const response = await context.request.get(new URL(modulePath, url).href);
        assert(response.ok());
        assert.match(response.headers()["content-type"], /^application\/wasm\b/);
        assert.deepEqual(WebAssembly.Module.imports(await WebAssembly.compile(await response.body())), []);
        await edit("wasm", false);

        assert((await page.goto(new URL("/liste-declarative/auto/", url).href)).ok());
        await edit("auto", true);
        await page.waitForFunction(async () => {
            const { vrModule } = document.querySelector("[data-vr-mode=auto]").dataset;
            return Boolean(await caches.match(vrModule));
        });
        await edit("auto", true);
        assert((await page.reload()).ok());
        await edit("auto", false);
        console.log("Chromium : liste .vr générée depuis le .deb, serveur, WebAssembly et Auto (cache froid et chaud)");
    } finally {
        await context.close();
    }
}

async function validate() {
    if (listSource) await addListPages(listSource);
    const server = spawn("valareborn", listSource ? ["run", "--no-reload"] : ["run"], {
        detached: true,
        env: { ...process.env, PORT: port },
        stdio: "inherit",
    });
    const stopped = new Promise((resolve, reject) => {
        server.once("exit", resolve);
        server.once("error", reject);
    });
    try {
        await Promise.race([waitForServer(server), stopped.then(() => {
            throw new Error("valareborn run a quitté prématurément");
        })]);
        const browser = await chromium.launch();
        try {
            if (listSource) {
                await validateLists(browser);
                return;
            }
            const page = await browser.newPage();
            page.setDefaultTimeout(30_000);
            const response = await page.goto(url);
            assert((await response.text()).includes(`<h1>${originalTitle}</h1>`), "HTML SSR absent");
            await page.getByRole("link", { name: "Ouvrir le formulaire" }).click();
            await page.getByRole("textbox", { name: "Nom" }).fill("Camille");
            await page.getByRole("button", { name: "Envoyer" }).click();
            await page.getByText("Bonjour, Camille !", { exact: true }).waitFor();
            await page.goto(url);
            await page.getByRole("link", { name: "Ouvrir le compteur" }).click();
            await page.getByRole("button", { name: "Incrémenter" }).click();
            await page.locator("output").getByText("1", { exact: true }).waitFor();
            console.log("Chromium : SSR, soumission du formulaire et clic du compteur validés");

            await page.goto(url);
            const original = await readFile(file, "utf8");
            const changed = original.replace(originalTitle, changedTitle);
            await writeFile(file, changed);
            await page.getByRole("heading", { name: changedTitle, exact: true }).waitFor();
            const diagnostic = page.locator("#vr-dev-error");
            await writeFile(file, changed.replace("@rendermode Static", "@rendermode Invalide"));
            await diagnostic.filter({ hasText: "mode de rendu inconnu" }).waitFor();
            assert(await page.getByRole("heading", { name: changedTitle, exact: true }).isVisible());
            const fresh = await fetch(url);
            assert(fresh.ok && (await fresh.text()).includes(`<h1>${changedTitle}</h1>`));
            await writeFile(file, original.replace(originalTitle, fixedTitle));
            await page.getByRole("heading", { name: fixedTitle, exact: true }).waitFor();
            await diagnostic.waitFor({ state: "detached" });
            assert.equal(server.exitCode, null);
            console.log("Chromium : rechargement, dernière version servie pendant l’erreur et reprise validés");

            const counterFile = "pages/counter.vr";
            const counter = await readFile(counterFile, "utf8");
            const reloaded = page.waitForEvent("framenavigated", frame => frame === page.mainFrame());
            await writeFile(counterFile, counter.replace("@code {", `
<form @onsubmit="enregistrer">
    <label>Pseudo <input name="vr-payload"></label>
    <button type="submit">Valider</button>
</form>
<p id="submitted">{{ submitted }}</p>

@code {
    private string submitted = "En attente";

    private void enregistrer (string value) {
        submitted = "Reçu : [%s]".printf (value);
    }
`));
            await reloaded;
            await page.getByRole("link", { name: "Ouvrir le compteur" }).click();
            await page.getByRole("textbox", { name: "Pseudo" }).fill("Élodie : <3");
            await page.getByRole("button", { name: "Valider" }).click();
            await page.locator("#submitted").getByText("Reçu : [Élodie : <3]", { exact: true }).waitFor();
            await page.getByRole("button", { name: "Valider" }).click();
            await page.locator("#submitted").getByText("Reçu : []", { exact: true }).waitFor();
            console.log("Chromium : @onsubmit transmet le texte, y compris une valeur vide");

            const visitor = await browser.newPage();
            visitor.setDefaultTimeout(30_000);
            try {
                const path = new URL("/fabrique/41/", url).href;
                await page.goto(path);
                await expectOutput(page, 42);
                await visitor.goto(path);
                await expectOutput(visitor, 43);
                await page.getByRole("button", { name: "Incrémenter" }).click();
                await expectOutput(page, 43);
                await page.getByRole("button", { name: "Incrémenter" }).click();
                await expectOutput(page, 44);
                assert.equal(await visitor.locator("output").textContent(), "43");
                await visitor.getByRole("button", { name: "Incrémenter" }).click();
                await expectOutput(visitor, 44);
                await visitor.getByRole("button", { name: "Incrémenter" }).click();
                await expectOutput(visitor, 45);
                assert.equal(await page.locator("output").textContent(), "44");
                console.log("Chromium : service injecté par @factory et état distinct pour deux visiteurs");
            } finally {
                await visitor.close();
            }
        } finally {
            await browser.close();
        }
    } finally {
        if (server.pid && server.exitCode === null && server.signalCode === null)
            process.kill(-server.pid, "SIGTERM");
        await stopped;
    }
}

validate().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
