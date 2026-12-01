const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { readFile, writeFile } = require("node:fs/promises");
const { setTimeout: delay } = require("node:timers/promises");
const { chromium } = require("playwright-core");

const port = process.env.PORT || "8080";
const url = `http://127.0.0.1:${port}/`;
const file = "pages/home.vr";
const originalTitle = "Bienvenue dans ValaReborn";
const changedTitle = "Bonjour depuis mon-app";
const fixedTitle = "Page corrigée";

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

async function validate() {
    const server = spawn("valareborn", ["run"], {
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
