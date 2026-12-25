const assert = require("node:assert/strict");
const { chromium } = require("playwright-core");
const [origin, email, password] = process.argv.slice(2);

async function exercise(browser) {
    const context = await browser.newContext();
    context.setDefaultTimeout(5000);
    await context.addInitScript(() => {
        window.WebSocket = class extends WebSocket {
            constructor(...args) {
                super(...args);
                window.connection = this;
            }
        };
    });
    const first = await context.newPage();
    const second = await context.newPage();
    const frames = [];
    first.on("websocket", socket => socket.on("framesent", frame => frames.push(frame.payload)));
    await first.goto(origin);
    const login = first.locator('form[action="/login/"]');
    await login.locator("[name=email]").fill(email);
    await login.locator("[name=password]").fill(password);
    await login.locator("button").click();
    await first.waitForURL("**/member/");
    await second.goto(origin + "/member/");
    const ready = page => page.locator("button[data-vr-event]:enabled").first().waitFor();
    await Promise.all([ready(first), ready(second)]);
    assert.equal(await first.locator("[data-vr-circuit-fallback]").isVisible(), false);
    const remove = (page, article) => page.locator("section").filter({ hasText: article })
        .getByRole("button", { name: "Retirer" }).click();
    await remove(first, "Carnets");
    await first.getByText("4 / 5 — En cours").waitFor();
    await remove(second, "Stylos");
    await second.getByText(/Modification concurrente/).waitFor();
    await remove(second, "Stylos");
    await second.getByText("3 / 5 — En cours").waitFor();
    await first.evaluate(() => window.connection.close());
    await first.getByText(/État rechargé/).waitFor();
    await first.getByText("3 / 5 — En cours").waitFor();
    assert.equal(frames.length, 1);
    await second.getByRole("button", { name: "Se déconnecter" }).click();
    await second.waitForURL(origin + "/");
    await remove(first, "Stylos");
    await first.getByText(/Accès interrompu/).waitFor();
    assert.equal(await first.locator("button[data-vr-event]:enabled").count(), 0);
}

(async () => {
    const browser = await chromium.launch();
    try { await exercise(browser); }
    finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
