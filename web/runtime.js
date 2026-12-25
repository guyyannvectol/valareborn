const wasmCache = "valareborn-wasm-v1";
const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
const encoder = new TextEncoder();
const maxEventPayload = 4096;
const development = document.querySelector('meta[name="vr-dev"]')?.content;
const devStateStorage = "valareborn-dev-state";
const devModules = new Map();
const warmDevModules = new Set();

async function cachedModule(url) {
    if (!("caches" in window)) return null;
    return caches.open(wasmCache).then(cache => cache.match(url)).catch(() => null);
}

async function fetchModule(url) {
    const response = await fetch(url);
    if (!response.ok) throw new Error(`Module WebAssembly indisponible : ${url}`);
    const cacheCopy = response.clone();
    const module = await WebAssembly.compile(await response.arrayBuffer());
    if ("caches" in window) {
        try {
            await (await caches.open(wasmCache)).put(url, cacheCopy);
        } catch {
            // WebAssembly also works without persistent storage.
        }
    }
    return module;
}

function fetchDevModule(url) {
    if (!devModules.has(url)) {
        const versioned = new URL(url, location.href);
        versioned.searchParams.set("dev", development);
        devModules.set(url, (async () => {
            const response = await fetch(versioned, { cache: "no-store" });
            if (!response.ok) throw new Error(`Module WebAssembly indisponible : ${url}`);
            const module = await WebAssembly.compile(await response.arrayBuffer());
            warmDevModules.add(url);
            return module;
        })().catch(error => {
            devModules.delete(url);
            throw error;
        }));
    }
    return devModules.get(url);
}

function readString(memory, start) {
    const bytes = new Uint8Array(memory.buffer);
    const end = bytes.indexOf(0, start);
    if (start <= 0 || end < 0) throw new Error("Chaîne WebAssembly invalide");
    return decoder.decode(bytes.subarray(start, end));
}

function mountWasm(element, module, previous) {
    const exports = new WebAssembly.Instance(module).exports;
    const view = element.firstElementChild;
    const encoded = element.dataset.vrInitialText;
    if (encoded !== undefined) return mountTextWasm(view, exports, encoded, previous);

    const { memory, vr_view, vr_dispatch } = exports;
    view.innerHTML = readString(memory, vr_view());
    let state = Number.isInteger(previous) ? previous : Number(element.dataset.vrInitial);
    const outputs = view.querySelectorAll("[data-vr-state]");
    const update = () => outputs.forEach(output => { output.textContent = state; });
    update();
    return {
        state: () => state,
        dispatch(eventId, payload) {
            if (payload !== "") return;
            state = vr_dispatch(state, eventId);
            update();
        },
    };
}

function mountTextWasm(view, exports, encoded, previous) {
    const { memory, malloc, free, vr_text_validate, vr_text_view, vr_text_dispatch } = exports;
    function withStrings(values, call) {
        const pointers = [];
        try {
            for (const value of values) {
                const bytes = encoder.encode(value);
                const pointer = malloc(bytes.length + 1);
                if (!pointer) throw new Error("Allocation WebAssembly impossible");
                pointers.push(pointer);
                const buffer = new Uint8Array(memory.buffer, pointer, bytes.length + 1);
                buffer.set(bytes);
                buffer[bytes.length] = 0;
            }
            return call(...pointers);
        } finally {
            pointers.forEach(pointer => free(pointer));
        }
    }

    function takeString(pointer) {
        try {
            return readString(memory, pointer);
        } finally {
            if (pointer) free(pointer);
        }
    }

    const valid = value => typeof value === "string" && !value.includes("\0") &&
        withStrings([value], vr_text_validate);
    let state = previous;
    if (!valid(state)) {
        state = decoder.decode(Uint8Array.from(atob(encoded), char => char.charCodeAt(0)));
        if (!valid(state)) throw new Error("État WebAssembly initial invalide");
    }
    function render(value) {
        return withStrings([value], pointer => takeString(vr_text_view(pointer)));
    }
    updateView(view, render(state));
    return {
        state: () => state,
        dispatch(eventId, payload) {
            const next = withStrings([state, payload], (current, data) => {
                const result = vr_text_dispatch(current, eventId, data);
                return result ? takeString(result) : null;
            });
            if (next === null) return;
            updateView(view, render(next));
            state = next;
        },
    };
}

function syncBoundControls(root) {
    if (!root) return;
    for (const select of root.querySelectorAll("select[data-vr-value]")) {
        select.value = select.dataset.vrValue;
    }
}

// A component can opt in to restoring focus (and text cursor selection) after replacing its view.
function updateView(view, html) {
    const active = document.activeElement;
    const key = view.contains(active) ? active.dataset.vrFocus : undefined;
    let selection;
    if (key !== undefined && (active instanceof HTMLInputElement || active instanceof HTMLTextAreaElement)) {
        try {
            if (active.selectionStart !== null && active.selectionEnd !== null) {
                selection = [active.selectionStart, active.selectionEnd, active.selectionDirection ?? "none"];
            }
        } catch {
            // Some input types (checkbox, email, number) do not expose text selection.
        }
    }
    view.innerHTML = html;
    syncBoundControls(view);
    if (key !== undefined) {
        const target = Array.from(view.querySelectorAll("[data-vr-focus]"))
            .find(element => element.dataset.vrFocus === key);
        if (target) {
            target.focus();
            if (selection && (target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement)) {
                try {
                    const max = target.value.length;
                    target.setSelectionRange(
                        Math.min(selection[0], max), Math.min(selection[1], max), selection[2]
                    );
                } catch {
                    // Ignore unsupported input types.
                }
            }
        }
    }
}

async function fetchEventPayload(path, signal) {
    const url = new URL(path, location.origin);
    if (!path.startsWith("/") || path.startsWith("//") || url.origin !== location.origin || url.hash)
        throw new Error("Un chemin local sans fragment est attendu");
    const response = await fetch(url, { signal, mode: "same-origin", redirect: "error" });
    const reader = response.body?.getReader();
    if (!reader) throw new Error("Réponse HTTP sans contenu");
    const payload = new Uint8Array(maxEventPayload);
    let length = 0;
    try {
        if (!response.ok || !/^text\/plain(?:\s*;|$)/i.test(response.headers.get("Content-Type") ?? ""))
            throw new Error("Réponse HTTP en texte brut attendue");
        while (true) {
            const { done, value } = await reader.read();
            if (done) return decoder.decode(payload.subarray(0, length));
            if (value.length > payload.length - length) throw new Error("Réponse HTTP trop longue");
            payload.set(value, length);
            length += value.length;
        }
    } finally {
        await reader.cancel().catch(() => {});
    }
}

function mountPage(page, restored = new Map()) {
    const controller = new AbortController();
    const options = { signal: controller.signal };
    const serverViews = new Map();
    const handlers = new Map();
    const wasmStates = new Map();
    const stateKeys = new Map();
    const duplicates = new Set();
    let socket;
    let connected;
    let circuitReady = false;
    let circuitRetry;
    let circuitDelay = 250;
    const privateCircuit = page.dataset.vrTicket?.startsWith("p.v1.");
    const resumable = privateCircuit || page.dataset.vrTicket?.startsWith("r.v1.");
    const status = privateCircuit && page.querySelector("[data-vr-circuit-status]");
    let challenge;
    let interrupted = false;
    if (privateCircuit) {
        for (const fallback of page.querySelectorAll("[data-vr-circuit-fallback]")) fallback.hidden = true;
        if (status) status.textContent = "Connexion…";
    }
    if (resumable) page.dataset.vrDisconnected = "";
    syncBoundControls(page);

    function connectCircuit() {
        const url = new URL(`/_vr/socket?${page.dataset.vrTicket}`, location.href);
        url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
        const current = new WebSocket(url);
        const initializedViews = new Set();
        const pendingViews = new Map();
        const pendingPatches = [];
        socket = current;
        connected = new Promise(resolve => {
            current.addEventListener("open", resolve, { once: true });
            current.addEventListener("close", resolve, { once: true });
        });
        if (!resumable) current.addEventListener("open", () => {
            for (const [id, view] of serverViews) {
                if (!view.hasChildNodes()) current.send(`${id}:0`);
            }
        }, options);
        current.addEventListener("message", ({ data }) => {
            if (data.startsWith("children\n")) {
                const patch = JSON.parse(data.slice(9));
                if (privateCircuit) pendingPatches.push(patch);
                else applyChildrenPatch(patch);
                return;
            }
            if (privateCircuit && data.startsWith("ready\n")) {
                const [, next, conflict] = data.split("\n");
                for (const [view, html] of pendingViews) updateView(view, html);
                pendingViews.clear();
                for (const patch of pendingPatches.splice(0)) applyChildrenPatch(patch);
                if (status) status.textContent = conflict ? "Modification concurrente. Vérifiez les valeurs avant de réessayer."
                    : interrupted ? "État rechargé. Vérifiez les valeurs avant de réessayer."
                    : challenge ? "État confirmé." : "";
                interrupted = false;
                challenge = next;
            }
            if (resumable && data.startsWith("ready\n")) {
                circuitReady = true;
                circuitDelay = 250;
                delete page.dataset.vrDisconnected;
                for (const id of serverViews.keys()) {
                    if (!privateCircuit && !initializedViews.has(id)) current.send(`${id}:0`);
                }
                return;
            }
            const delimiter = data.indexOf("\n");
            const id = data.slice(0, delimiter);
            const view = serverViews.get(id);
            if (view) {
                if (resumable) initializedViews.add(id);
                if (privateCircuit) pendingViews.set(view, data.slice(delimiter + 1));
                else updateView(view, data.slice(delimiter + 1));
            }
        }, options);
        current.addEventListener("close", event => {
            circuitReady = false;
            interrupted = true;
            if (status) status.textContent = event.code === 1008
                ? "Accès interrompu. Rechargez la page pour vous reconnecter."
                : "Connexion interrompue. Nouvelle tentative sans répéter la dernière action…";
            page.dataset.vrDisconnected = "";
            for (const view of serverViews.values()) disable(view);
            if (resumable && event.code !== 1008) {
                circuitRetry = setTimeout(connectCircuit, circuitDelay);
                circuitDelay = Math.min(circuitDelay * 2, 5000);
            }
        }, options);
    }

    function mountServer(element, alreadyRendered = false) {
        const id = element.dataset.vrComponent;
        serverViews.set(id, element.firstElementChild);
        if (resumable && !circuitReady) disable(element.firstElementChild);
        if (!socket) {
            connectCircuit();
        } else if (!alreadyRendered && socket.readyState === WebSocket.OPEN &&
                   (resumable ? circuitReady : !element.firstElementChild.hasChildNodes())) {
            socket.send(`${id}:0`);
        } else if (socket.readyState >= WebSocket.CLOSING) {
            disable(element.firstElementChild);
        }
        return async (eventId, payload) => {
            if (resumable) {
                if (!circuitReady) return;
            } else {
                await connected;
            }
            if (controller.signal.aborted) return;
            if (socket.readyState !== WebSocket.OPEN) return;
            const event = payload === "" ? `${id}:${eventId}` : `${id}:${eventId}:${payload}`;
            if (privateCircuit) {
                circuitReady = false;
                for (const view of serverViews.values()) disable(view);
                if (status) status.textContent = "Confirmation en attente…";
                socket.send(`${challenge}:${event}`);
            } else socket.send(event);
        };
    }

    function unmountSubtree(rootElement) {
        if (!rootElement) return;
        for (const nested of rootElement.querySelectorAll("[data-vr-component]")) {
            serverViews.delete(nested.dataset.vrComponent);
            handlers.delete(nested);
        }
        serverViews.delete(rootElement.dataset.vrComponent);
        handlers.delete(rootElement);
        rootElement.remove();
    }

    function mountDynamicServerSubtree(rootElement) {
        syncBoundControls(rootElement);
        const nodes = rootElement.matches("[data-vr-mode]")
            ? [rootElement, ...rootElement.querySelectorAll("[data-vr-mode]")]
            : Array.from(rootElement.querySelectorAll("[data-vr-mode]"));
        for (const element of nodes) {
            handlers.set(element, Promise.resolve({ host: "server", dispatch: mountServer(element, true) }));
        }
    }

    function applyChildrenPatch(patch) {
        const parentView = serverViews.get(String(patch.parent));
        const parentElement = parentView?.parentElement;
        if (!parentElement) return;
        for (const removedId of patch.removed ?? []) {
            const view = serverViews.get(String(removedId));
            const element = view?.parentElement ??
                Array.from(parentElement.children).find(child => child.dataset?.vrComponent === String(removedId));
            unmountSubtree(element);
        }
        const addedById = new Map();
        for (const item of patch.added ?? []) {
            const template = document.createElement("template");
            template.innerHTML = item.html.trim();
            const element = template.content.firstElementChild;
            if (!element) continue;
            mountDynamicServerSubtree(element);
            addedById.set(String(item.id), element);
        }
        const existingById = new Map();
        for (const child of Array.from(parentElement.children)) {
            if (child.dataset?.vrComponent) existingById.set(child.dataset.vrComponent, child);
        }
        let anchor = parentElement.firstElementChild;
        for (const rawId of patch.order ?? []) {
            const id = String(rawId);
            const element = addedById.get(id) ?? existingById.get(id);
            if (!element) continue;
            if (anchor.nextElementSibling !== element) {
                parentElement.insertBefore(element, anchor.nextElementSibling);
            }
            anchor = element;
        }
    }

    const disable = view => view.querySelectorAll("button[data-vr-event], form[data-vr-event] button, [data-vr-bind]").forEach(control => {
        control.disabled = true;
    });

    if (development) {
        for (const { dataset } of page.querySelectorAll("[data-vr-dev-state]")) {
            const key = dataset.vrDevState;
            if (stateKeys.has(key)) duplicates.add(key);
            stateKeys.set(key, JSON.stringify([key, dataset.vrMode, new URL(dataset.vrModule, location.href).pathname]));
        }
    }

    for (const element of page.querySelectorAll("[data-vr-mode]")) {
        const { vrMode: mode, vrModule: url } = element.dataset;
        const key = element.dataset.vrDevState;
        const stateKey = duplicates.has(key) ? undefined : stateKeys.get(key);
        const previous = restored.get(stateKey);
        const parent = element.parentElement.closest("[data-vr-mode]");
        // Auto descendants use the same host as their parent.
        const inherited = parent && handlers.get(parent);
        const ready = Promise.resolve(inherited).then(async parentMount => {
            if (controller.signal.aborted || (inherited && !parentMount)) return null;
            if (mode === "server" || parentMount?.host === "server") {
                if (mode === "auto") void warmModule(url);
                return { host: "server", dispatch: mountServer(element) };
            }
            const cached = development ? null : await cachedModule(url);
            if (controller.signal.aborted) return null;
            try {
                if (cached || mode === "wasm" || parentMount?.host === "wasm" ||
                    (development && (previous !== undefined || warmDevModules.has(url)))) {
                    const module = development ? await fetchDevModule(url) : cached
                        ? await WebAssembly.compile(await cached.arrayBuffer()).catch(() => fetchModule(url))
                        : await fetchModule(url);
                    if (controller.signal.aborted) return null;
                     const mount = mountWasm(element, module, previous);
                    if (stateKey !== undefined) wasmStates.set(stateKey, mount.state);
                    return { host: "wasm", dispatch: mount.dispatch };
                }
            } catch (error) {
                if (mode !== "auto" || parentMount?.host === "wasm") throw error;
            }
            if (controller.signal.aborted) return null;
            void warmModule(url);
            return { host: "server", dispatch: mountServer(element) };
        }).catch(error => {
            console.error(error);
            disable(element.firstElementChild);
            return null;
        });
        handlers.set(element, ready);
    }

    async function sendEvent(control, payload) {
        const ready = handlers.get(control.closest("[data-vr-component]"));
        const eventId = Number(control.dataset.vrEvent);
        if (!ready || (eventId | 0) !== eventId || eventId === 0 ||
            payload.includes("\0") || encoder.encode(payload).length > maxEventPayload) return;
        try {
            const mount = await ready;
            if (!controller.signal.aborted) await mount?.dispatch(eventId, payload);
        } catch (error) {
            console.error(error);
        }
    }

    async function fetchAndDispatch(button) {
        if (button.dataset.vrFetchState === "loading") return;
        button.dataset.vrFetchState = "loading";
        button.setAttribute("aria-busy", "true");
        try {
            const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(5000)]);
            const payload = await fetchEventPayload(button.dataset.vrFetch, signal);
            if (payload.includes("\0")) throw new Error("Texte HTTP invalide");
            if (!signal.aborted && page.contains(button)) await sendEvent(button, payload);
            delete button.dataset.vrFetchState;
        } catch {
            if (!controller.signal.aborted) button.dataset.vrFetchState = "error";
        } finally {
            button.removeAttribute("aria-busy");
        }
    }

    function sendBoundValue(target) {
        if (target.disabled) return;
        const value = target instanceof HTMLInputElement && target.type === "checkbox"
            ? (target.checked ? "1" : "0") : target.value;
        void sendEvent(target, value);
    }

    page.addEventListener("click", event => {
        const button = event.target.closest("button[data-vr-event]");
        if (!button || button.disabled || (button.type !== "button" && button.form)) return;
        if (button.hasAttribute("data-vr-fetch"))
            void fetchAndDispatch(button);
        else
            void sendEvent(button, button.dataset.vrPayload ?? "");
    }, options);
    page.addEventListener("change", event => {
        const target = event.target;
        if (target instanceof HTMLElement && target.matches("[data-vr-event][data-vr-bind=change]"))
            sendBoundValue(target);
    }, options);
    page.addEventListener("input", event => {
        const target = event.target;
        if (target instanceof HTMLElement && target.matches("[data-vr-event][data-vr-bind=input]"))
            sendBoundValue(target);
    }, options);
    page.addEventListener("submit", event => {
        const form = event.target;
        if (!form.matches("form[data-vr-event]")) return;
        event.preventDefault();
        const field = form.elements.namedItem("vr-payload");
        if (field === null)
            void sendEvent(form, "");
        else if ((field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement) && !field.disabled)
            void sendEvent(form, field.value);
    }, options);

    return {
        snapshot: () => Array.from(wasmStates, ([key, state]) => [key, state()]),
        unmount() {
            controller.abort();
            clearTimeout(circuitRetry);
            socket?.close();
        },
    };
}

async function warmModule(url) {
    try {
        if (development) {
            await fetchDevModule(url);
            return;
        }
        if (!await cachedModule(url)) await fetchModule(url);
    } catch {
        // The current mount remains interactive on the server.
    }
}

let page = document.querySelector("#vr-page");
let mounted = mountPage(page, development ? takeDevState() : undefined);
let navigation;

async function navigate(url, push) {
    navigation?.abort();
    navigation = new AbortController();
    const { signal } = navigation;
    try {
        const response = await fetch(url, development ? { signal, cache: "no-store" } : { signal });
        if (!response.ok || response.redirected) throw new Error("Navigation HTTP");
        const parsed = new DOMParser().parseFromString(await response.text(), "text/html");
        if (development && parsed.querySelector('meta[name="vr-dev"]')?.content !== development)
            throw new Error("Version du serveur modifiée");
        const next = parsed.querySelector("#vr-page[data-vr-navigate]");
        if (!next) throw new Error("Navigation complète requise");
        if (signal.aborted) return;
        mounted.unmount();
        if (push) history.pushState(null, "", url);
        document.title = parsed.title;
        page.replaceWith(next);
        page = next;
        mounted = mountPage(page);
        if (push) window.scrollTo(0, 0);
    } catch {
        if (!signal.aborted) location.assign(url);
    }
}

document.addEventListener("click", event => {
    if (!page.hasAttribute("data-vr-navigate") || event.defaultPrevented || event.button !== 0 ||
        event.metaKey || event.altKey || event.ctrlKey || event.shiftKey) return;
    const link = event.target.closest("a[href]");
    if (!link || link.target || link.hasAttribute("download") || link.hasAttribute("data-vr-full-load")) return;
    const url = new URL(link.href);
    if (url.origin !== location.origin || url.hash) return;
    event.preventDefault();
    void navigate(url, true);
});
window.addEventListener("popstate", () => {
    if (page.hasAttribute("data-vr-navigate")) void navigate(location.href, false);
});
window.addEventListener("pagehide", event => {
    if (event.persisted) mounted.unmount();
});
window.addEventListener("pageshow", event => {
    if (event.persisted && page.hasAttribute("data-vr-ticket") && !page.dataset.vrTicket.startsWith("r.v1."))
        location.reload();
    else if (event.persisted) mounted = mountPage(page);
});

if (page.hasAttribute("data-vr-pwa") && "serviceWorker" in navigator) {
    void navigator.serviceWorker.register("/sw.js").catch(error => console.warn(error));
}

function takeDevState() {
    try {
        const saved = JSON.parse(sessionStorage.getItem(devStateStorage));
        sessionStorage.removeItem(devStateStorage);
        if (saved?.revision === development && saved.url === location.href)
            return new Map(saved.components.filter(([, state]) =>
                typeof state === "string" || Number.isInteger(state)));
    } catch {
        // Storage can be unavailable; the component then uses its normal initial state.
    }
    return new Map();
}

function replaceStylesheet(css) {
    const active = document.querySelector('link[rel="stylesheet"][href^="/_vr/style.css"]');
    if (!active) return Promise.resolve();
    const next = active.cloneNode();
    const url = new URL(active.href);
    url.searchParams.set("css", css);
    next.setAttribute("href", url.pathname + url.search);
    return new Promise((resolve, reject) => {
        next.addEventListener("load", () => { active.remove(); resolve(); }, { once: true });
        next.addEventListener("error", () => { next.remove(); reject(new Error("CSS indisponible")); }, { once: true });
        active.after(next);
    });
}

function watchDevelopment() {
    const url = new URL("/_vr/dev-updates", location.href);
    url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
    const initialRetry = 200;
    let retry = initialRetry;
    let timer;
    let socket;
    let watching = true;
    let css;
    let wantedCSS;
    let loadingCSS = false;
    let diagnostic;

    async function refreshCSS() {
        if (!watching || loadingCSS || !wantedCSS || wantedCSS === css) return;
        loadingCSS = true;
        const next = wantedCSS;
        try {
            await replaceStylesheet(next);
            css = next;
        } catch (error) {
            console.warn(error);
        } finally {
            loadingCSS = false;
            if (wantedCSS !== next) void refreshCSS();
        }
    }

    function apply(status) {
        if (status.revision !== development) {
            try {
                sessionStorage.setItem(devStateStorage, JSON.stringify({
                    revision: status.revision, url: location.href, components: mounted.snapshot(),
                }));
            } catch {
                // Reload even if the browser cannot save WebAssembly state.
            }
            watching = false;
            location.reload();
            return;
        }
        if (status.error) {
            if (!diagnostic) {
                diagnostic = document.createElement("pre");
                diagnostic.setAttribute("role", "alert");
                diagnostic.tabIndex = 0;
                diagnostic.id = "vr-dev-error";
                diagnostic.style.cssText = "max-height:30vh;overflow:auto;padding:1rem;background:#380d18;" +
                    "color:white;white-space:pre-wrap;overflow-wrap:anywhere";
                page.before(diagnostic);
            }
            const message = `ValaReborn dev — dernière version compilée toujours disponible\n\n${status.error}`;
            if (diagnostic.textContent !== message) diagnostic.textContent = message;
        } else if (diagnostic) {
            diagnostic.remove();
            diagnostic = undefined;
        }
        wantedCSS = status.css;
        void refreshCSS();
    }

    function connect() {
        const current = new WebSocket(url);
        socket = current;
        current.addEventListener("message", event => {
            if (watching && current === socket) {
                retry = initialRetry;
                apply(JSON.parse(event.data));
            }
        });
        current.addEventListener("close", () => {
            if (watching && current === socket) {
                timer = setTimeout(connect, retry);
                retry = Math.min(retry * 2, 3000);
            }
        });
    }

    window.addEventListener("pagehide", () => {
        watching = false;
        clearTimeout(timer);
        socket?.close();
    });
    window.addEventListener("pageshow", event => {
        if (event.persisted && !page.hasAttribute("data-vr-ticket")) {
            watching = true;
            connect();
        }
    });
    connect();
}

if (development) {
    if ("serviceWorker" in navigator) {
        void navigator.serviceWorker.getRegistration("/").then(registration => {
            const worker = registration?.active ?? registration?.waiting ?? registration?.installing;
            if (registration?.scope === `${location.origin}/` && worker?.scriptURL === `${location.origin}/sw.js`)
                return registration.unregister();
        }).catch(error => console.warn(error));
    }
    watchDevelopment();
}
