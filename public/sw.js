/* XO Arena Pro service worker.
   - The page is network-first, so a deploy shows up on the next load.
   - Assets are requested with ?v=<content hash>; those URLs never change
     content, so they are served cache-first.
   - Live endpoints are never touched: the browser handles them directly. */
"use strict";

const BUILD = "__BUILD__";
const CACHE = "xo-arena-" + BUILD;
const PRECACHE = "__PRECACHE__";
const BYPASS = ["/socket.io", "/health", "/stats", "/leaderboard", "/auth"];

self.addEventListener("install", event => {
  event.waitUntil(
    caches.open(CACHE)
      .then(cache => cache.addAll(Array.isArray(PRECACHE) ? PRECACHE : ["/"]))
      .catch(() => {})
      .then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(key => key.startsWith("xo-arena-") && key !== CACHE).map(key => caches.delete(key))))
      .then(() => self.clients.claim())
  );
});

function bypassed(url) {
  return BYPASS.some(path => url.pathname === path || url.pathname.startsWith(path + "/"));
}

self.addEventListener("fetch", event => {
  const request = event.request;
  if (request.method !== "GET") return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin || bypassed(url)) return;

  // Page: always try the network first so updates land immediately.
  if (request.mode === "navigate") {
    event.respondWith(
      fetch(request)
        .then(response => {
          if (response.ok) {
            const copy = response.clone();
            caches.open(CACHE).then(cache => cache.put("/", copy)).catch(() => {});
          }
          return response;
        })
        .catch(() => caches.match("/").then(cached => cached || Response.error()))
    );
    return;
  }

  // Content-hashed assets: cache-first, they are immutable.
  if (url.searchParams.has("v")) {
    event.respondWith(
      caches.match(request).then(cached => cached || fetch(request).then(response => {
        if (response.ok) {
          const copy = response.clone();
          caches.open(CACHE).then(cache => cache.put(request, copy)).catch(() => {});
        }
        return response;
      }))
    );
  }
  // Everything else (icons, manifest, sw.js itself) goes to the network.
});
