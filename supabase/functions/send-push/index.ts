// Supabase Edge Function: send-push
// Called by the database trigger when a row is added to smarthr_notifications.
// Secrets needed (Supabase dashboard > Edge Functions > Secrets):
//   FIREBASE_SERVICE_ACCOUNT  full JSON of the Firebase service account key
//   PUSH_SECRET               any long random text; must equal push_settings.secret
import { createClient } from 'npm:@supabase/supabase-js@2';

const serviceAccount = JSON.parse(Deno.env.get('FIREBASE_SERVICE_ACCOUNT') ?? '{}');
const pushSecret = Deno.env.get('PUSH_SECRET') ?? '';

function base64Url(data: string | ArrayBuffer): string {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : new Uint8Array(data);
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function googleAccessToken(): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = base64Url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = base64Url(JSON.stringify({
    iss: serviceAccount.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  }));
  const pem = String(serviceAccount.private_key ?? '')
    .replace(/-----BEGIN PRIVATE KEY-----/, '')
    .replace(/-----END PRIVATE KEY-----/, '')
    .replace(/\s+/g, '');
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    'pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'],
  );
  const signature = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(`${header}.${claim}`));
  const jwt = `${header}.${claim}.${base64Url(signature)}`;
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: jwt }),
  });
  const json = await res.json();
  if (!json.access_token) throw new Error('Google token error: ' + JSON.stringify(json));
  return json.access_token as string;
}

Deno.serve(async (req) => {
  if (!pushSecret || req.headers.get('x-push-secret') !== pushSecret) {
    return new Response('forbidden', { status: 403 });
  }
  try {
    const n = await req.json();
    const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
    const { data: rows } = await admin.from('push_tokens').select('token').eq('user_id', n.recipient_id);
    if (!rows || rows.length === 0) return new Response('no tokens', { status: 200 });

    const accessToken = await googleAccessToken();
    const url = `https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`;
    let sent = 0;
    for (const { token } of rows) {
      const res = await fetch(url, {
        method: 'POST',
        headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          message: {
            token,
            notification: { title: String(n.title ?? 'SmartHr'), body: String(n.body ?? '') },
            data: { event_type: String(n.event_type ?? ''), id: String(n.id ?? '') },
            android: { priority: 'HIGH', notification: { sound: 'default' } },
            webpush: { fcm_options: { link: '/' } },
          },
        }),
      });
      if (res.ok) {
        sent++;
      } else {
        const err = await res.text();
        if (res.status === 404 || err.includes('UNREGISTERED')) {
          await admin.from('push_tokens').delete().eq('token', token); // phone/browser no longer valid
        }
      }
    }
    return new Response(JSON.stringify({ sent }), { status: 200 });
  } catch (e) {
    return new Response(String(e), { status: 500 });
  }
});
