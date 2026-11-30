// Push notifications: APNs (iOS) and FCM HTTP v1 (Android), signed with
// WebCrypto so the same code runs in Node and Workers. APNs requires HTTP/2;
// Node passes its own `apnsTransport` (node:http2). In a Worker the plain
// fetch transport is used — see docs/DEPLOY.md if Apple rejects it.
import { b64url, utf8 } from './util.js';

function pemToDer(pem) {
  const b64 = String(pem).replace(/\\n/g, '\n').replace(/-----[^-]+-----/g, '').replace(/\s+/g, '');
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function jwt(header, claims, key, alg) {
  const head = `${b64url(utf8(JSON.stringify(header)))}.${b64url(utf8(JSON.stringify(claims)))}`;
  const sig = await crypto.subtle.sign(alg, key, utf8(head));
  return `${head}.${b64url(sig)}`;
}

export function createPusher(cfg, { apnsTransport, log = console } = {}) {
  let apnsJwt = null;
  let apnsJwtAt = 0;
  let fcmToken = null;
  let fcmTokenExp = 0;

  async function apnsBearer() {
    if (apnsJwt && Date.now() - apnsJwtAt < 45 * 60 * 1000) return apnsJwt;
    const key = await crypto.subtle.importKey('pkcs8', pemToDer(cfg.apns.privateKey), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
    apnsJwt = await jwt({ alg: 'ES256', kid: cfg.apns.keyId }, { iss: cfg.apns.teamId, iat: Math.floor(Date.now() / 1000) }, key, { name: 'ECDSA', hash: 'SHA-256' });
    apnsJwtAt = Date.now();
    return apnsJwt;
  }

  async function fcmBearer() {
    if (fcmToken && Date.now() < fcmTokenExp) return fcmToken;
    const sa = typeof cfg.fcm.serviceAccount === 'string' ? JSON.parse(cfg.fcm.serviceAccount) : cfg.fcm.serviceAccount;
    const key = await crypto.subtle.importKey('pkcs8', pemToDer(sa.private_key), { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
    const now = Math.floor(Date.now() / 1000);
    const aud = sa.token_uri || 'https://oauth2.googleapis.com/token';
    const assertion = await jwt({ alg: 'RS256', typ: 'JWT' },
      { iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud, iat: now, exp: now + 3600 }, key, 'RSASSA-PKCS1-v1_5');
    const res = await fetch(aud, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: `grant_type=${encodeURIComponent('urn:ietf:params:oauth:grant-type:jwt-bearer')}&assertion=${assertion}`,
    });
    if (!res.ok) throw new Error(`FCM auth ${res.status}`);
    const body = await res.json();
    fcmToken = body.access_token;
    fcmTokenExp = Date.now() + (body.expires_in - 120) * 1000;
    return fcmToken;
  }

  const fetchApns = async ({ host, path, headers, body }) => {
    const res = await fetch(`https://${host}${path}`, { method: 'POST', headers, body });
    return { status: res.status, body: await res.text() };
  };

  async function sendApns(device, payload) {
    const host = device.env === 'sandbox' ? 'api.sandbox.push.apple.com' : 'api.push.apple.com';
    const body = JSON.stringify({
      aps: { alert: { title: payload.title, body: payload.body }, sound: 'default', 'thread-id': payload.sid || payload.gid },
      gid: payload.gid, sid: payload.sid,
    });
    const headers = {
      authorization: `bearer ${await apnsBearer()}`,
      'apns-topic': cfg.apns.topic, 'apns-push-type': 'alert', 'apns-priority': '10',
      'content-type': 'application/json',
    };
    const r = await (apnsTransport || fetchApns)({ host, path: `/3/device/${device.token}`, headers, body });
    if (r.status === 410 || (r.status === 400 && /BadDeviceToken|DeviceTokenNotForTopic/.test(r.body))) return 'gone';
    if (r.status >= 300) throw new Error(`APNs ${r.status} ${r.body.slice(0, 120)}`);
    return 'ok';
  }

  async function sendFcm(device, payload) {
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${cfg.fcm.projectId}/messages:send`, {
      method: 'POST',
      headers: { authorization: `Bearer ${await fcmBearer()}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        message: {
          token: device.token,
          notification: { title: payload.title, body: payload.body },
          data: { gid: payload.gid || '', sid: payload.sid || '' },
          android: { priority: 'high', notification: { tag: payload.sid || payload.gid || 'shout', channel_id: 'shout' } },
        },
      }),
    });
    if (res.status === 404) return 'gone';
    const text = await res.text();
    if (res.status === 400 && /UNREGISTERED|INVALID_ARGUMENT/.test(text)) return 'gone';
    if (!res.ok) throw new Error(`FCM ${res.status} ${text.slice(0, 120)}`);
    return 'ok';
  }

  return {
    enabled: !!(cfg.apns || cfg.fcm),
    // devices: [{token, platform, env}] → tokens that are gone (to delete)
    async send(devices, payload) {
      const gone = [];
      await Promise.all(devices.map(async (d) => {
        try {
          let r = 'skip';
          if (d.platform === 'ios' && cfg.apns) r = await sendApns(d, payload);
          else if (d.platform === 'android' && cfg.fcm) r = await sendFcm(d, payload);
          if (r === 'gone') gone.push(d.token);
        } catch (e) {
          log.warn?.(`push to ${d.platform} failed: ${e.message}`);
        }
      }));
      return gone;
    },
  };
}
