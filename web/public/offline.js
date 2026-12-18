// Only the public shell and static assets are safe to cache. Drawings stay
// encrypted in IndexedDB. Never intercept API, OAuth or invitation responses.
const shell = "flowcydraw-shell-v1";
function asset(url) {
  const { origin, pathname } = new URL(url, self.location.origin);
  return (
    origin === self.location.origin &&
    (pathname.startsWith("/_next/static/") ||
      pathname.startsWith("/fonts/") ||
      pathname === "/icon.png")
  );
}
self.addEventListener("activate", (event) =>
  event.waitUntil(self.clients.claim()),
);
// Scripts loaded before the worker took control are needed for offline reloads.
// Keep the previous working shell if an update or network loss interrupts
// caching. Next.js names static chunks by content, so versions can coexist.
async function cacheShell(assets) {
  const cache = await caches.open(shell);
  const page = await fetch("/", { cache: "no-store", redirect: "error" });
  if (!page.ok || !page.headers.get("content-type")?.includes("text/html"))
    return;
  const urls = new Set(assets.filter(asset));
  const html = await page.clone().text();
  for (const [, path] of html.matchAll(/(?:src|href)="(\/_next\/static\/[^"]+)"/g))
    urls.add(new URL(path, self.location.origin).href);
  await Promise.all(
    Array.from(urls, async (url) => {
      if (!(await cache.match(url))) await cache.add(url);
    }),
  );
  await cache.put("/", page);
}
self.addEventListener("message", (event) => {
  if (Array.isArray(event.data?.assets))
    event.waitUntil(cacheShell(event.data.assets).catch(() => {}));
});
async function navigate(request) {
  const response = await fetch(request).catch(() => undefined);
  if (response && response.status < 500) return response;
  const cache = await caches.open(shell);
  return (await cache.match("/")) ?? response ?? Response.error();
}
self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (
    request.mode === "navigate" &&
    url.origin === self.location.origin &&
    (url.pathname === "/" || /^\/r\/[\w-]+$/.test(url.pathname))
  ) {
    event.respondWith(navigate(request));
  } else if (asset(url)) {
    event.respondWith(
      (async () => {
        const cache = await caches.open(shell);
        const hit = await cache.match(request);
        if (hit) return hit;
        const response = await fetch(request);
        if (response.ok && !response.redirected)
          await cache.put(request, response.clone()).catch(() => {});
        return response;
      })(),
    );
  }
});
