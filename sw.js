// Minimal classic service worker: enough for installability, no caching.
// A deploy must never be pinned to stale assets, so every request is left to
// the network as if the worker were not there.
self.addEventListener("install", () => {
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener("fetch", () => {
  // Intentionally empty: the browser serves the request from the network.
});
