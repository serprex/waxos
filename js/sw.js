// Programs wait by sleeping on shared memory, which browsers only allow on pages served with these
// headers. GitHub Pages can't set them, so this service worker adds them
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));

self.addEventListener("fetch", (e) => {
  if (new URL(e.request.url).origin !== location.origin) return;
  e.respondWith(
    fetch(e.request).then((r) => {
      if (!r.status) return r;
      const headers = new Headers(r.headers);
      headers.set("Cross-Origin-Opener-Policy", "same-origin");
      headers.set("Cross-Origin-Embedder-Policy", "require-corp");
      headers.set("Cross-Origin-Resource-Policy", "same-origin");
      const body = [204, 205, 304].includes(r.status) ? null : r.body;
      return new Response(body, {
        status: r.status,
        statusText: r.statusText,
        headers,
      });
    }),
  );
});
