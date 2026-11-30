// The group vault: secrets the agent can use (typed into websites by its
// computer) but never read. AES-GCM with a per-group key derived (HKDF) from
// SHOUT_SECRET, via WebCrypto so it runs in Node and Workers.
import { b64url, b64urlDecode, utf8 } from './util.js';

const keys = new Map();

async function groupKey(secret, gid) {
  const id = `${secret}\u0000${gid}`;
  if (!keys.has(id)) {
    keys.set(id, (async () => {
      const base = await crypto.subtle.importKey('raw', utf8(secret), 'HKDF', false, ['deriveKey']);
      return crypto.subtle.deriveKey(
        { name: 'HKDF', hash: 'SHA-256', salt: utf8(`shout-vault:${gid}`), info: utf8('shout vault v1') },
        base, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt'],
      );
    })());
  }
  return keys.get(id);
}

export async function seal(secret, gid, name, value) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: utf8(name) }, await groupKey(secret, gid), utf8(String(value)));
  return { iv: b64url(iv), ct: b64url(ct) };
}

export async function unseal(secret, gid, name, sealed) {
  const pt = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: b64urlDecode(sealed.iv), additionalData: utf8(name) }, await groupKey(secret, gid), b64urlDecode(sealed.ct));
  return new TextDecoder().decode(pt);
}

export const SECRET_NAME = /^[a-z][a-z0-9_]{1,39}$/;
