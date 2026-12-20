// Added to the service worker by next-pwa: shows Minimal Stroke OS phone alerts and opens the right screen on tap.
self.addEventListener('push', (event) => {
  let d = {};
  try { d = event.data ? event.data.json() : {}; } catch { d = { title: 'Minimal Stroke OS', body: event.data && event.data.text() }; }
  event.waitUntil(self.registration.showNotification(d.title || 'Minimal Stroke OS', {
    body: d.body || '',
    icon: '/icons/ms_icon.svg',
    badge: '/icons/ms_icon.svg',
    data: { url: d.url || '/' },
    requireInteraction: !!d.urgent,
  }));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const url = new URL((event.notification.data && event.notification.data.url) || '/', self.location.origin).href;
  event.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((list) => {
    for (const c of list) { if (c.url === url && 'focus' in c) return c.focus(); }
    return self.clients.openWindow(url);
  }));
});
