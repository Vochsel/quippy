// Signed tokens (HMAC-SHA256 via WebCrypto), so any Worker isolate can verify a
// token without a database hop.
//   user token: { u }                      long-lived, identifies a person
//   view token: { u, g, s, exp, k:"v" }    a pinned page's scoped, short-lived key
import { b64url, b64urlDecode, utf8 } from './util.js';

const keys = new Map();

async function key(secret) {
  if (!keys.has(secret)) {
    keys.set(secret, crypto.subtle.importKey('raw', utf8(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign', 'verify']));
  }
  return keys.get(secret);
}

export async function sign(secret, payload) {
  const body = b64url(utf8(JSON.stringify(payload)));
  const sig = await crypto.subtle.sign('HMAC', await key(secret), utf8(body));
  return `${body}.${b64url(sig)}`;
}

export async function verify(secret, token) {
  if (typeof token !== 'string' || !token.includes('.')) return null;
  const [body, sig] = token.split('.');
  try {
    const ok = await crypto.subtle.verify('HMAC', await key(secret), b64urlDecode(sig), utf8(body));
    if (!ok) return null;
    const payload = JSON.parse(new TextDecoder().decode(b64urlDecode(body)));
    if (payload.exp && Date.now() > payload.exp) return null;
    return payload;
  } catch {
    return null;
  }
}

export const userToken = (secret, userId) => sign(secret, { u: userId, iat: Date.now() });

export async function verifyUser(secret, token) {
  const p = await verify(secret, token);
  return p && p.u && !p.k ? p.u : null;
}

export const viewToken = (secret, { userId, groupId, spaceId, ttlMs = 12 * 3600 * 1000 }) =>
  sign(secret, { k: 'v', u: userId, g: groupId, s: spaceId, exp: Date.now() + ttlMs });

export async function verifyView(secret, token) {
  const p = await verify(secret, token);
  return p && p.k === 'v' ? { userId: p.u, groupId: p.g, spaceId: p.s } : null;
}

export function bearer(request) {
  const h = request.headers.get('authorization') || '';
  return h.toLowerCase().startsWith('bearer ') ? h.slice(7).trim() : '';
}
