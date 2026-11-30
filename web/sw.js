const CACHE = "valareborn-offline-v1";
const OFFLINE = "/offline/";
const assets = ["/_vr/runtime.js", "/_vr/style.css", "/manifest.webmanifest", "/icon.svg"];

self.addEventListener("install", event => {
    event.waitUntil((async () => {
        const cache = await caches.open(CACHE);
        const page = await fetch(OFFLINE, { cache: "reload" });
        if (!page.ok) throw new Error("Page hors ligne indisponible");
        const html = await page.clone().text();
        const modules = Array.from(html.matchAll(/data-vr-module="(\/_vr\/[^"]+)"/g), match => match[1]);
        await cache.addAll([...assets, ...new Set(modules)].map(url => new Request(url, { cache: "reload" })));
        await cache.put(OFFLINE, page);
        await self.skipWaiting();
    })());
});

self.addEventListener("activate", event => event.waitUntil(self.clients.claim()));

self.addEventListener("fetch", event => {
    const { request } = event;
    const url = new URL(request.url);
    if (request.method !== "GET" || url.origin !== location.origin) return;
    if (url.pathname !== OFFLINE && !assets.includes(url.pathname) && !url.pathname.endsWith(".wasm")) return;
    event.respondWith((async () => {
        try {
            return await fetch(request);
        } catch (error) {
            const cache = await caches.open(CACHE);
            const response = await cache.match(request);
            if (response) return response;
            throw error;
        }
    })());
});
