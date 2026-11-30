const wasmCache = "valareborn-wasm-v1";
const decoder = new TextDecoder();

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

async function mountWasm(element, module) {
    const { memory, vr_view, vr_dispatch } = (await WebAssembly.instantiate(module)).exports;
    const bytes = new Uint8Array(memory.buffer);
    const start = vr_view();
    const end = bytes.indexOf(0, start);
    if (start < 0 || end < 0) throw new Error("Vue WebAssembly invalide");
    const view = element.firstElementChild;
    view.innerHTML = decoder.decode(bytes.subarray(start, end));
    let state = Number(element.dataset.vrInitial);
    const outputs = view.querySelectorAll("[data-vr-state]");
    const update = () => outputs.forEach(output => { output.textContent = state; });
    update();
    return eventId => {
        state = vr_dispatch(state, eventId);
        update();
    };
}

function mountPage(page) {
    const controller = new AbortController();
    const options = { signal: controller.signal };
    const serverViews = new Map();
    const handlers = new Map();
    let socket;
    let connected;

    function mountServer(element) {
        const id = element.dataset.vrComponent;
        serverViews.set(id, element.firstElementChild);
        if (!socket) {
            const url = new URL(`/_vr/socket?${page.dataset.vrTicket}`, location.href);
            url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
            socket = new WebSocket(url);
            connected = new Promise(resolve => {
                socket.addEventListener("open", resolve, { once: true });
                socket.addEventListener("close", resolve, { once: true });
            });
            socket.addEventListener("open", () => {
                for (const [mountedId, view] of serverViews) {
                    if (!view.hasChildNodes()) socket.send(`${mountedId}:0`);
                }
            }, options);
            socket.addEventListener("message", ({ data }) => {
                const delimiter = data.indexOf("\n");
                const view = serverViews.get(data.slice(0, delimiter));
                if (view) view.innerHTML = data.slice(delimiter + 1);
            }, options);
            socket.addEventListener("close", () => {
                page.dataset.vrDisconnected = "";
                for (const view of serverViews.values()) disable(view);
            }, options);
        } else if (socket.readyState === WebSocket.OPEN && !element.firstElementChild.hasChildNodes()) {
            socket.send(`${id}:0`);
        } else if (socket.readyState >= WebSocket.CLOSING) {
            disable(element.firstElementChild);
        }
        return async eventId => {
            await connected;
            if (controller.signal.aborted) return;
            if (socket.readyState === WebSocket.OPEN) socket.send(`${id}:${eventId}`);
        };
    }

    const disable = view => view.querySelectorAll("button[data-vr-event]").forEach(button => {
        button.disabled = true;
    });

    for (const element of page.querySelectorAll("[data-vr-mode]")) {
        const { vrMode: mode, vrModule: url } = element.dataset;
        const parent = element.parentElement.closest("[data-vr-mode]");
        // Auto descendants use the same host as their parent.
        const inherited = parent && handlers.get(parent);
        const ready = Promise.resolve(inherited).then(async parentMount => {
            if (controller.signal.aborted || (inherited && !parentMount)) return null;
            if (mode === "server" || parentMount?.host === "server") {
                if (mode === "auto") void warmModule(url);
                return { host: "server", dispatch: mountServer(element) };
            }
            const cached = await cachedModule(url);
            if (controller.signal.aborted) return null;
            try {
                if (cached || mode === "wasm" || parentMount?.host === "wasm") {
                    const module = cached
                        ? await WebAssembly.compile(await cached.arrayBuffer()).catch(() => fetchModule(url))
                        : await fetchModule(url);
                    if (controller.signal.aborted) return null;
                    return { host: "wasm", dispatch: await mountWasm(element, module) };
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

    page.addEventListener("click", async event => {
        const button = event.target.closest("button[data-vr-event]");
        const ready = handlers.get(button?.closest("[data-vr-component]"));
        if (!ready || button.disabled) return;
        const mount = await ready;
        if (!controller.signal.aborted) mount?.dispatch(Number(button.dataset.vrEvent));
    }, options);

    return () => {
        controller.abort();
        socket?.close();
    };
}

async function warmModule(url) {
    try {
        if (!await cachedModule(url)) await fetchModule(url);
    } catch {
        // The current mount remains interactive on the server.
    }
}

let page = document.querySelector("#vr-page");
let unmount = mountPage(page);
let navigation;

async function navigate(url, push) {
    navigation?.abort();
    navigation = new AbortController();
    const { signal } = navigation;
    try {
        const response = await fetch(url, { signal });
        if (!response.ok || response.redirected) throw new Error("Navigation HTTP");
        const parsed = new DOMParser().parseFromString(await response.text(), "text/html");
        const next = parsed.querySelector("#vr-page[data-vr-navigate]");
        if (!next) throw new Error("Navigation complète requise");
        if (signal.aborted) return;
        unmount();
        if (push) history.pushState(null, "", url);
        document.title = parsed.title;
        page.replaceWith(next);
        page = next;
        unmount = mountPage(page);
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
    if (event.persisted) unmount();
});
window.addEventListener("pageshow", event => {
    if (event.persisted && page.hasAttribute("data-vr-ticket")) location.reload();
    else if (event.persisted) unmount = mountPage(page);
});

if (page.hasAttribute("data-vr-pwa") && "serviceWorker" in navigator) {
    void navigator.serviceWorker.register("/sw.js").catch(error => console.warn(error));
}
