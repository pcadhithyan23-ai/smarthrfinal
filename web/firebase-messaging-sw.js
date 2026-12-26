// Shows push notifications when the SmartHr tab is closed or in the background.
importScripts('https://www.gstatic.com/firebasejs/11.9.1/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/11.9.1/firebase-messaging-compat.js');

firebase.initializeApp({
  apiKey: 'AIzaSyAQKPakLJLpabYIhrLxE_I-e330StI3-LM',
  authDomain: 'smarthr-f2e1b.firebaseapp.com',
  projectId: 'smarthr-f2e1b',
  storageBucket: 'smarthr-f2e1b.firebasestorage.app',
  messagingSenderId: '1045962198481',
  appId: '1:1045962198481:web:aeb82a379f7ead7ecda4f0',
  measurementId: 'G-DMYFSQDQ91'
});

// Messages that carry a notification payload are displayed by the browser automatically.
firebase.messaging();

self.addEventListener('notificationclick', function (event) {
  event.notification.close();
  event.waitUntil(
    clients.matchAll({ type: 'window', includeUncontrolled: true }).then(function (clientList) {
      for (var i = 0; i < clientList.length; i++) {
        var client = clientList[i];
        if ('focus' in client) {
          return client.focus();
        }
      }
      if (clients.openWindow) {
        return clients.openWindow('/');
      }
    })
  );
});
