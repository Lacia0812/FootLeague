// Replaces the caching worker of earlier releases: browsers that still have it fetch this file, drop the old cache and reload once.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil((async () => {
  for (const name of await caches.keys()) await caches.delete(name);
  await self.registration.unregister();
  // The old release sent every guest from / to /login before this ran: bring them back to the landing page.
  for (const client of await self.clients.matchAll({ type: 'window' })) client.navigate(new URL(client.url).pathname === '/login' ? '/' : client.url);
})()));
