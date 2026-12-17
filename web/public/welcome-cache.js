// Retire the original onboarding worker for existing installations.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) =>
  event.waitUntil(caches.delete("flowcydraw-welcome-v1").then(() => self.registration.unregister())),
);
