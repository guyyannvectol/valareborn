const assert = require("node:assert/strict");
const { randomBytes } = require("node:crypto");
const { execFileSync } = require("node:child_process");
const { EventEmitter, on } = require("node:events");
const { readFileSync } = require("node:fs");
const http = require("node:http");
const https = require("node:https");
const { chromium } = require("playwright-core");

const [httpPort, tlsPort, key, cert, ...composeCommand] = process.argv.slice(2);
const origin = `https://127.0.0.1:${tlsPort}`;
const instanceHeader = "x-vr-upstream";
const routeCookie = "vr_instance";
const counter = (page, mode = "server") => page.locator(`[data-vr-mode="${mode}"] > [data-vr-view]`);

async function click(view, value) {
    await view.getByRole("button", { name: "Incrémenter" }).click();
    await view.locator("output").getByText(String(value), { exact: true }).waitFor();
}

function compose(...args) {
    return execFileSync(composeCommand[0], [...composeCommand.slice(1), ...args],
        { encoding: "utf8", timeout: 45000 }).trim();
}

function redis(...args) {
    return compose("exec", "-T", "redis", "redis-cli", "--raw", ...args);
}

async function checkRecoveryWithoutRedis(context) {
    const page = await context.newPage();
    page.setDefaultTimeout(10000);
    await page.clock.install();
    await page.addInitScript(() => {
        window.vrCircuitCloses = [];
        window.vrCircuitOpenings = 0;
        const WebSocket = window.WebSocket;
        window.WebSocket = class extends WebSocket {
            constructor(...args) {
                super(...args);
                if (new URL(this.url).search.startsWith("?r.v1.")) {
                    window.vrCircuitOpenings++;
                    this.addEventListener("close", event => window.vrCircuitCloses.push(event.code));
                }
            }
        };
    });
    assert((await page.goto(origin + "/reprise/")).ok());
    const ticket = await page.locator("#vr-page").getAttribute("data-vr-ticket");
    await page.evaluate(() => { window.vrRecoveredWithoutReload = true; });
    const view = counter(page);
    const button = view.getByRole("button", { name: "Incrémenter" });
    const output = view.locator("output");
    const disconnected = page.locator("#vr-page[data-vr-disconnected]");
    await click(view, 1);
    await click(view, 2);
    assert.equal(redis("SAVE"), "OK");
    compose("stop", "redis");
    try {
        assert.equal((await page.request.get(origin + "/reprise/")).status(), 503);
        await button.click();
        try {
            await page.waitForFunction(() => window.vrCircuitCloses.filter(code => code === 1011).length >= 2);
        } catch (error) {
            const closes = await page.evaluate(() => window.vrCircuitCloses);
            throw new Error(`Codes de fermeture WebSocket observés : ${closes.join(", ")}`, { cause: error });
        }
        await disconnected.waitFor();
        assert(await button.isDisabled());
        assert.equal(await output.textContent(), "2");
    } finally {
        compose("start", "redis");
    }
    await disconnected.waitFor({ state: "detached" });
    assert.equal(await output.textContent(), "2");
    await click(view, 3);

    assert.equal(redis("EXPIRE", `vr:circuit:valareborn-demo-v1:${ticket}`, "0"), "1");
    await button.click();
    await page.waitForFunction(() => window.vrCircuitCloses.includes(1008));
    assert.deepEqual(await page.evaluate(() => window.vrCircuitCloses.slice(-2)), [1011, 1008]);
    assert.equal(await output.textContent(), "3");
    assert(await button.isDisabled());
    assert.equal(await page.evaluate(() => window.vrRecoveredWithoutReload), true);
    const openings = await page.evaluate(() => window.vrCircuitOpenings);
    await page.clock.runFor(6000);
    assert.equal(await page.evaluate(() => window.vrCircuitOpenings), openings);

    assert((await page.reload()).ok());
    await output.getByText("0", { exact: true }).waitFor();
    await click(view, 1);
    await page.close();
    console.log("Redis indisponible : 503 à la création, 1011 puis reprise ; expiration : 1008, état neuf après rechargement.");
}

async function observeSockets(page) {
    const cdp = await page.context().newCDPSession(page);
    await cdp.send("Network.enable");
    const sockets = new Map();
    const events = new EventEmitter();
    cdp.on("Network.webSocketCreated", ({ requestId, url }) => {
        sockets.set(requestId, { url: new URL(url), frames: [], closed: false });
    });
    cdp.on("Network.webSocketHandshakeResponseReceived", ({ requestId, response }) => {
        const socket = sockets.get(requestId);
        socket.status = response.status;
        socket.instance = Object.entries(response.headers)
            .find(([name]) => name.toLowerCase() === instanceHeader)?.[1];
        events.emit("handshake", socket);
    });
    cdp.on("Network.webSocketFrameSent", ({ requestId, response }) => {
        sockets.get(requestId).frames.push(response.payloadData);
    });
    cdp.on("Network.webSocketClosed", ({ requestId }) => { sockets.get(requestId).closed = true; });
    return async (matches, previous) => {
        const accepts = socket => socket !== previous && socket.status && matches(socket.url);
        const existing = [...sockets.values()].find(accepts);
        if (existing) return existing;
        // CDP notifications can arrive after page.evaluate reports that a socket opened.
        for await (const [socket] of on(events, "handshake", { signal: AbortSignal.timeout(10000) })) {
            if (accepts(socket)) return socket;
        }
    };
}

async function circuit(response, handshake, expectedInstance) {
    assert(response.ok());
    const instance = response.headers()[instanceHeader];
    assert(instance, `En-tête ${instanceHeader} absent du rendu HTTP`);
    if (expectedInstance) assert.equal(instance, expectedInstance);
    const ticket = (await response.text()).match(/data-vr-ticket="([^"]+)"/)?.[1];
    assert(ticket, "Ticket absent du rendu HTTP");
    const socket = await handshake(url => url.pathname === "/_vr/socket" && url.search.slice(1) === ticket);
    assert.equal(socket.url.protocol, new URL(response.url()).protocol === "https:" ? "wss:" : "ws:");
    assert.equal(socket.status, 101);
    assert.equal(socket.instance, instance, "Le WebSocket doit atteindre l’instance du rendu HTTP");
    return socket;
}

function upgrade(path, requestOrigin, cookie) {
    return new Promise((resolve, reject) => {
        const request = https.get(origin + path, {
            agent: false,
            rejectUnauthorized: false,
            headers: {
                Origin: requestOrigin, Cookie: cookie, Connection: "Upgrade", Upgrade: "websocket",
                "Sec-WebSocket-Version": "13", "Sec-WebSocket-Key": randomBytes(16).toString("base64"),
            },
        }, response => {
            response.resume();
            resolve(response);
        });
        request.on("upgrade", (response, socket) => {
            socket.destroy();
            resolve(response);
        });
        request.on("error", error => reject(new Error(
            `Upgrade ${path.split("?")[0]} avec Origin ${requestOrigin} : ${error.message}`, { cause: error })));
        request.setTimeout(5000, () => request.destroy(new Error("Délai de l’upgrade dépassé")));
    });
}

async function checkOrigin(context, instance, otherInstance) {
    const response = await context.request.get(origin + "/sans-prerendu/");
    assert(response.ok());
    assert.equal(response.headers()[instanceHeader], instance);
    const ticket = (await response.text()).match(/data-vr-ticket="([^"]+)"/)?.[1];
    assert(ticket);
    const cookie = (await context.cookies(origin)).map(({ name, value }) => `${name}=${value}`).join("; ");
    for (const path of [`/_vr/socket?${ticket}`, "/ws/annonces"]) {
        for (const forbidden of [origin.replace("https:", "http:"), "https://example.invalid"]) {
            const denied = await upgrade(path, forbidden, cookie);
            assert.equal(denied.statusCode, 403);
        }
        // A tab may have received a different affinity cookie since the render.
        // The circuit must still open on the issuer of the ticket.
        const affinity = path.startsWith("/_vr/") ? `${routeCookie}=${otherInstance}` : cookie;
        const accepted = await upgrade(path, origin, affinity);
        assert.equal(accepted.statusCode, 101);
        assert.equal(accepted.headers[instanceHeader], instance);
    }

    const login = await context.request.get(origin + "/admin/login/");
    assert(login.ok());
    const cookies = await context.cookies(origin + "/admin/login/");
    assert(cookies.some(entry => entry.name === "vr_login_csrf" && entry.secure));
}

async function openChannel(page, handshake, instance) {
    await page.evaluate(() => new Promise((resolve, reject) => {
        const socket = new WebSocket(`wss://${location.host}/ws/annonces`);
        window.annonces = socket;
        socket.addEventListener("open", resolve, { once: true });
        socket.addEventListener("error", reject, { once: true });
    }));
    const channel = await handshake(url => url.pathname === "/ws/annonces");
    assert.equal(channel.status, 101);
    assert.equal(channel.instance, instance);
}

async function checkChannels(sender, receiver) {
    await receiver.evaluate(() => {
        window.received = [];
        window.annonces.addEventListener("message", event => window.received.push(event.data));
    });
    const text = `Redis entre instances : été ${randomBytes(8).toString("hex")}`;
    await sender.evaluate(text => window.annonces.send(text), text);
    await receiver.waitForFunction(text => window.received.includes(text), text);
}

function probeUpstream(address) {
    const url = new URL(address);
    const client = url.protocol === "https:" ? https : http;
    return new Promise((resolve, reject) => {
        const request = client.get(url, {
            agent: false,
            rejectUnauthorized: false,
        }, response => {
            response.resume();
            response.on("end", () => resolve({
                status: response.statusCode,
                instance: response.headers[instanceHeader] || "",
            }));
        });
        request.on("error", reject);
        request.setTimeout(3000, () => request.destroy(new Error("Délai de sonde dépassé")));
    });
}

async function waitForBothUpstreams(address, timeoutMs = 25000) {
    const deadline = Date.now() + timeoutMs;
    let previous = null;
    let lastDetail = "aucune réponse";
    while (Date.now() < deadline) {
        try {
            const { status, instance } = await probeUpstream(address);
            lastDetail = `HTTP ${status} (${instance || "sans en-tête"})`;
            if (status === 200 && (instance === "app" || instance === "app2")) {
                if (previous && previous !== instance) {
                    return;
                }
                previous = instance;
            } else {
                previous = null;
            }
        } catch (error) {
            previous = null;
            lastDetail = error.message;
        }
        await new Promise(resolve => setTimeout(resolve, 250));
    }
    throw new Error(`Upstreams app et app2 non prêts sur ${address} après ${timeoutMs} ms (${lastDetail})`);
}

async function openVisitors(browser, address) {
    await waitForBothUpstreams(address);
    // Both contexts start with an empty cookie jar and use the same local proxy address.
    const secure = new URL(address).protocol === "https:";
    const visitors = [];
    for (let i = 0; i < 2; i++) {
        const context = await browser.newContext({ ignoreHTTPSErrors: secure, serviceWorkers: "block" });
        assert.deepEqual(await context.cookies(), []);
        const page = await context.newPage();
        page.setDefaultTimeout(10000);
        const handshake = await observeSockets(page);
        const response = await page.goto(address);
        await click(counter(page), 1);
        const initial = await circuit(response, handshake);
        const cookie = (await context.cookies(address)).find(cookie => cookie.name === routeCookie);
        assert(cookie, `Cookie ${routeCookie} absent après le rendu HTTP`);
        assert.equal(cookie.value, initial.instance);
        assert.equal(cookie.secure, secure);
        visitors.push({ context, page, handshake, instance: initial.instance });
    }
    assert.deepEqual(visitors.map(({ instance }) => instance).sort(), ["app", "app2"]);
    console.log(`Affinité page/WebSocket validée sur app et app2 en ${secure ? "HTTPS" : "HTTP"}.`);
    return visitors;
}

async function validate(browser) {
    const visitors = await openVisitors(browser, origin);
    const recoverable = await visitors[0].context.newPage();
    recoverable.setDefaultTimeout(10000);
    const recoveryHandshake = await observeSockets(recoverable);
    const recoveryResponse = await recoverable.goto(origin + "/reprise/");
    assert(recoveryResponse.ok());
    const ticket = await recoverable.locator("#vr-page").getAttribute("data-vr-ticket");
    assert.match(ticket, /^r\.v1\.[a-f0-9]{64}$/);
    const matchesRecovery = url => url.pathname === "/_vr/socket" && url.search.slice(1) === ticket;
    const originalSocket = await recoveryHandshake(matchesRecovery);
    assert.equal(originalSocket.status, 101);
    await recoverable.waitForFunction(() => !document.querySelector("#vr-page").hasAttribute("data-vr-disconnected"));
    await click(counter(recoverable), 1);
    await recoverable.evaluate(() => { window.vrRecoveredWithoutReload = true; });
    const a = visitors.find(visitor => visitor.instance === originalSocket.instance);
    const b = visitors.find(visitor => visitor !== a);
    assert(a && b);
    await click(counter(a.page), 2);
    assert.equal(await counter(b.page).locator("output").textContent(), "1");

    for (const visitor of visitors) {
        const { page, handshake, instance } = visitor;
        await page.evaluate(() => { window.vrNavigationTest = true; });
        // Make the module unavailable so Auto uses this circuit’s server.
        await page.route(/\/_vr\/[^?]+\.wasm(?:\?|$)/, route => route.abort());
        const [response] = await Promise.all([
            page.waitForResponse(response => new URL(response.url()).pathname === "/mix/"),
            page.getByRole("link", { name: "Modes mixtes" }).click(),
        ]);
        await page.waitForURL("**/mix/");
        assert.equal(await page.evaluate(() => window.vrNavigationTest), true);
        await click(counter(page), 1);
        await click(counter(page, "auto"), 1);
        visitor.active = await circuit(response, handshake, instance);
        const autoId = await counter(page, "auto").locator("..").getAttribute("data-vr-component");
        assert(visitor.active.frames.includes(`${autoId}:1`), "Auto doit envoyer l’événement au serveur");
        await openChannel(page, handshake, instance);
    }
    await checkOrigin(a.context, a.instance, b.instance);
    await checkChannels(a.page, b.page);
    console.log("Navigation améliorée, Auto côté serveur, états indépendants, origines HTTPS et Redis validés.");
    await checkRecoveryWithoutRedis(a.context);

    assert(!a.active.closed && !b.active.closed);
    compose("kill", "-s", "SIGKILL", a.instance);
    const recovered = await recoveryHandshake(matchesRecovery, originalSocket);
    assert.equal(recovered.status, 101);
    assert.equal(recovered.instance, b.instance);
    await recoverable.waitForFunction(() => !document.querySelector("#vr-page").hasAttribute("data-vr-disconnected"));
    assert.equal(await counter(recoverable).locator("output").textContent(), "1");
    assert.equal(await recoverable.evaluate(() => window.vrRecoveredWithoutReload), true);
    await click(counter(recoverable), 2);
    await click(counter(b.page), 2);
    assert(!b.active.closed, "Le circuit du visiteur sur l’instance restante doit rester ouvert");
    await a.page.locator("#vr-page[data-vr-disconnected]").waitFor();
    assert(a.active.closed, "L’ancien circuit doit être fermé");
    assert.equal(await counter(a.page).locator("output").textContent(), "1");
    const reloaded = await a.page.reload();
    await counter(a.page).locator("output").getByText("0", { exact: true }).waitFor();
    await click(counter(a.page), 1);
    await circuit(reloaded, a.handshake, b.instance);
    assert((await a.context.cookies(origin)).some(cookie => cookie.name === routeCookie && cookie.value === b.instance));
    assert.equal(await counter(b.page).locator("output").textContent(), "2");
    await click(counter(b.page), 3);
    console.log("Perte d’une instance : reprise du compteur sans rechargement ; le circuit ordinaire repart de zéro après rechargement.");
}

// Model the public TLS terminator: preserve the browser’s Host and Origin,
// overwrite X-Forwarded-Proto, and relay both ordinary responses and upgrades.
function forward(request) {
    return http.request({
        host: "127.0.0.1", port: Number(httpPort), path: request.url, method: request.method,
        headers: { ...request.headers, "x-forwarded-proto": "https" },
    });
}

async function withBrowser(test) {
    const browser = await chromium.launch();
    try {
        await test(browser);
    } finally {
        await browser.close();
    }
}

(async () => {
    if (!tlsPort) {
        await withBrowser(browser => openVisitors(browser, `http://127.0.0.1:${httpPort}`));
        return;
    }

    const proxy = https.createServer({ key: readFileSync(key), cert: readFileSync(cert) }, (request, response) => {
        const upstream = forward(request);
        upstream.on("response", reply => {
            response.writeHead(reply.statusCode, reply.rawHeaders);
            reply.pipe(response);
        });
        upstream.on("error", error => response.destroy(error));
        request.pipe(upstream);
    });
    proxy.on("upgrade", (request, client, head) => {
        const upstream = forward(request);
        const writeHeaders = reply => {
            const lines = reply.rawHeaders.flatMap((header, i, headers) =>
                i % 2 === 0 ? [`${header}: ${headers[i + 1]}`] : []);
            client.write([`HTTP/1.1 ${reply.statusCode} ${reply.statusMessage}`, ...lines, "", ""].join("\r\n"));
        };
        upstream.on("response", reply => {
            reply.resume();
            client.end(`HTTP/1.1 ${reply.statusCode} ${reply.statusMessage}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
        });
        upstream.on("upgrade", (reply, backend, buffered) => {
            writeHeaders(reply);
            client.write(buffered);
            backend.write(head);
            client.on("error", () => backend.destroy());
            backend.on("error", () => client.destroy());
            client.on("close", () => backend.destroy());
            backend.on("close", () => client.destroy());
            client.pipe(backend).pipe(client);
        });
        upstream.on("error", () => client.destroy());
        upstream.end();
    });
    await new Promise((resolve, reject) => {
        proxy.once("error", reject);
        proxy.listen(Number(tlsPort), "127.0.0.1", resolve);
    });
    try {
        await withBrowser(validate);
    } finally {
        proxy.close();
    }
})().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
