// The front router, shared by both runtimes. It authenticates, talks to the
// directory, serves media and static files, and forwards group-scoped requests
// to the group (in-process on Node, the group's Durable Object on Cloudflare).
//
// deps = {
//   config, directory,                       // directory methods may be sync or async
//   groups: { fetch(gid, request, identity) → Response },
//   media: { put(key, body, contentType, size), get(key, rangeHeader) → Response|null },
//   staticFile(pathname) → Response|null,
// }
import { json, err, readJson, HttpError, cleanText } from './util.js';
import { userToken, verifyUser, verifyView, bearer } from './tokens.js';
import { SDK_SOURCE } from './sdk.js';
import { BUILTIN_APPS } from './builtin-apps.gen.js';
import { handleMcp } from './mcp.js';
import { Sandbox } from './sandbox.js';

const CORS = {
  'access-control-allow-origin': '*',
  'access-control-allow-headers': 'authorization, content-type',
  'access-control-allow-methods': 'GET, POST, PATCH, DELETE, OPTIONS',
};

const EXT = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/gif': 'gif', 'image/webp': 'webp', 'image/heic': 'heic', 'image/heif': 'heif',
  'video/mp4': 'mp4', 'video/quicktime': 'mov', 'video/webm': 'webm', 'video/3gpp': '3gp', 'video/x-m4v': 'm4v' };

export function originOf(request, config) {
  if (config.publicUrl) return config.publicUrl;
  const u = new URL(request.url);
  const proto = request.headers.get('x-forwarded-proto') || u.protocol.replace(':', '');
  const host = request.headers.get('x-forwarded-host') || request.headers.get('host') || u.host;
  return `${proto}://${host}`;
}

let builtinRefs = null;
export function builtinAppRefs(sandbox) {
  if (builtinRefs) return builtinRefs;
  builtinRefs = BUILTIN_APPS.map((a) => {
    const meta = sandbox.meta(a.logic);
    return { id: a.id, name: a.name, emoji: a.emoji, version: a.version, description: a.description, source: 'builtin',
      tools: meta.actions.filter((x) => x.hasRun).map(({ hasRun, ...t }) => t) };
  });
  return builtinRefs;
}

export function createApi(deps) {
  const { config, directory, groups, media, sandbox } = deps;
  const D = new Proxy(directory, { get: (t, k) => (typeof t[k] === 'function' ? (...a) => Promise.resolve(t[k](...a)) : t[k]) });

  async function authUser(request) {
    const uid = await verifyUser(config.secret, bearer(request));
    if (!uid) throw new HttpError('Sign in again', 401);
    const user = await D.getUser(uid);
    if (!user) throw new HttpError('Sign in again', 401);
    return user;
  }

  // Internal call into a group with a verified identity.
  async function callGroup(gid, method, path, body, user, origin) {
    const req = new Request(`http://group${path}`, { method, headers: { 'content-type': 'application/json' }, body: body === undefined ? undefined : JSON.stringify(body) });
    const res = await groups.fetch(gid, req, { user, view: null, origin });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new HttpError(data.error || `HTTP ${res.status}`, res.status);
    return data;
  }

  async function summaries(user, origin) {
    const gids = await D.groupIdsFor(user.id);
    const out = await Promise.all(gids.map((gid) => callGroup(gid, 'GET', `/internal/summary?user=${encodeURIComponent(user.id)}`, undefined, user, origin).catch(() => null)));
    return out.filter(Boolean);
  }

  // Authorize a WebSocket upgrade: returns { gid, user, view } or throws.
  async function authorizeSocket(request) {
    const url = new URL(request.url);
    const gid = url.searchParams.get('group');
    if (!gid) throw new HttpError('group is required');
    const viewTok = url.searchParams.get('view');
    if (viewTok) {
      const view = await verifyView(config.secret, viewTok);
      if (!view || view.groupId !== gid) throw new HttpError('This page has expired — reopen it', 401);
      const user = await D.getUser(view.userId);
      if (!user) throw new HttpError('Sign in again', 401);
      return { gid, user, view };
    }
    const uid = await verifyUser(config.secret, url.searchParams.get('token') || bearer(request));
    if (!uid) throw new HttpError('Sign in again', 401);
    const user = await D.getUser(uid);
    if (!user) throw new HttpError('Sign in again', 401);
    return { gid, user, view: null };
  }

  async function handle(request) {
    const url = new URL(request.url);
    const path = url.pathname;
    const method = request.method;
    if (method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS });
    const origin = originOf(request, config);
    try {
      const res = await route(request, url, path, method, origin);
      if (!(path.startsWith('/api/') || path === '/mcp') || res.status === 101) return res;
      // Responses from a Durable Object have immutable headers: copy before adding CORS.
      const out = new Response(res.body, { status: res.status, statusText: res.statusText, headers: new Headers(res.headers) });
      for (const [k, v] of Object.entries(CORS)) out.headers.set(k, v);
      return out;
    } catch (e) {
      if (e instanceof HttpError) return err(e.message, e.status);
      console.error(e);
      return err('Something went wrong on our side', 500);
    }
  }

  async function route(request, url, path, method, origin) {
    if (path === '/sdk.js') return new Response(SDK_SOURCE, { headers: { 'content-type': 'text/javascript; charset=utf-8', 'cache-control': 'public, max-age=300' } });
    if (path === '/health') return json({ ok: true });

    // ---- auth & me ----
    if (path === '/api/auth/register' && method === 'POST') {
      const body = await readJson(request);
      const user = await D.registerUser({ name: body.name }).catch((e) => { throw new HttpError(e.message); });
      return json({ token: await userToken(config.secret, user.id), user });
    }
    if (path === '/api/me' && method === 'GET') {
      const user = await authUser(request);
      return json({ user, groups: (await summaries(user, origin)).map((s) => s.group) });
    }
    if (path === '/api/me' && method === 'PATCH') {
      const user = await authUser(request);
      const body = await readJson(request);
      const next = await D.updateUser(user.id, { name: body.name, avatarUrl: body.avatarUrl }).catch((e) => { throw new HttpError(e.message); });
      for (const gid of await D.groupIdsFor(user.id)) await callGroup(gid, 'POST', '/internal/member', { user: next }, next, origin).catch(() => {});
      return json({ user: next });
    }
    if (path === '/api/me/devices' && method === 'POST') {
      const user = await authUser(request);
      const body = await readJson(request);
      await D.addDevice(user.id, { platform: body.platform, token: body.token, env: body.env }).catch((e) => { throw new HttpError(e.message); });
      return json({ ok: true });
    }
    if (path.startsWith('/api/me/devices/') && method === 'DELETE') {
      await authUser(request);
      await D.removeDevice(decodeURIComponent(path.split('/').pop()));
      return json({ ok: true });
    }
    if (path === '/api/home' && method === 'GET') {
      const user = await authUser(request);
      const list = await summaries(user, origin);
      const attention = list.flatMap((s) => s.attention).sort((a, b) => (a.due ?? Infinity) - (b.due ?? Infinity));
      return json({ attention, groups: list.map((s) => s.group) });
    }
    if (path === '/api/apps' && method === 'GET') return json({ apps: builtinAppRefs(sandbox) });

    // ---- groups ----
    if (path === '/api/groups' && method === 'POST') {
      const user = await authUser(request);
      const body = await readJson(request);
      const name = cleanText(body.name, 40);
      if (!name) throw new HttpError('Give the group a name');
      const g = await D.createGroup({ name, emoji: cleanText(body.emoji, 8) || '💬', ownerId: user.id });
      const starters = Array.isArray(body.starters) ? body.starters.filter((s) => BUILTIN_APPS.some((a) => a.id === s)) : [];
      const sum = await callGroup(g.id, 'POST', '/internal/init', { group: g, owner: user, starters }, user, origin);
      return json({ group: sum.group });
    }
    if (path === '/api/groups/join' && method === 'POST') {
      const user = await authUser(request);
      const body = await readJson(request);
      const g = await D.join(body.code, user.id);
      if (!g) throw new HttpError("That code doesn't match a group", 404);
      const sum = await callGroup(g.id, 'POST', '/internal/member', { user, role: 'member' }, user, origin);
      return json({ group: sum.group });
    }
    const lm = path.match(/^\/api\/groups\/(g_[a-z0-9]+)\/leave$/);
    if (lm && method === 'POST') {
      const user = await authUser(request);
      if (!(await D.isMember(user.id, lm[1]))) throw new HttpError("You're not in this group", 404);
      await D.leave(user.id, lm[1]);
      await callGroup(lm[1], 'POST', '/internal/leave', { userId: user.id }, user, origin);
      return json({ ok: true });
    }
    const gm = path.match(/^\/api\/groups\/(g_[a-z0-9]+)(\/.*)?$/);
    if (gm) {
      const user = await authUser(request);
      const res = await groups.fetch(gm[1], request, { user, view: null, origin });
      if (method === 'PATCH' && !gm[2] && res.ok) {
        const data = await res.clone().json().catch(() => null);
        if (data?.group) await D.renameGroup(gm[1], { name: data.group.name, emoji: data.group.emoji });
      }
      return res;
    }

    // ---- pinned pages ----
    const vm = path.match(/^\/v\/(g_[a-z0-9]+)\/([sd]_[a-z0-9]+)$/);
    if (vm) {
      const view = await verifyView(config.secret, url.searchParams.get('t'));
      if (!view) return new Response('<p style="font:16px system-ui;padding:24px">This page has expired. Go back and reopen the space.</p>', { status: 401, headers: { 'content-type': 'text/html' } });
      const user = await D.getUser(view.userId);
      return groups.fetch(vm[1], request, { user, view, origin });
    }

    // ---- media ----
    if (path === '/api/media' && method === 'POST') {
      const gid = url.searchParams.get('group');
      if (!gid) throw new HttpError('group is required');
      const tok = bearer(request);
      const view = await verifyView(config.secret, tok);
      let ok = false;
      if (view) ok = view.groupId === gid;
      else {
        const uid = await verifyUser(config.secret, tok);
        ok = !!uid && (await D.isMember(uid, gid));
      }
      if (!ok) throw new HttpError('Not allowed', 403);
      const type = (request.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
      const ext = EXT[type];
      if (!ext) throw new HttpError('Only photos and videos can be uploaded');
      const size = Number(request.headers.get('content-length') || 0);
      if (size > config.maxUploadBytes) throw new HttpError(`Too big — max ${Math.round(config.maxUploadBytes / 1048576)} MB`, 413);
      const key = `${gid}/${crypto.randomUUID().replace(/-/g, '')}.${ext}`;
      const stored = await media.put(key, request.body, type, size);
      return json({ url: `${origin}/media/${key}`, type: type.startsWith('video/') ? 'video' : 'image', mime: type, size: stored?.size ?? size });
    }
    if (path.startsWith('/media/') && (method === 'GET' || method === 'HEAD')) {
      const key = decodeURIComponent(path.slice('/media/'.length));
      if (!/^g_[a-z0-9]+\/[a-f0-9]{32}\.[a-z0-9]+$/.test(key)) return err('Not found', 404);
      const res = await media.get(key, request.headers.get('range'));
      return res || err('Not found', 404);
    }

    // ---- agents ----
    if (path === '/mcp') {
      if (method !== 'POST') return new Response('Use POST (MCP Streamable HTTP, JSON responses)', { status: 405, headers: { allow: 'POST' } });
      const user = await authUser(request);
      return handleMcp(request, {
        call: (gid, m, p, b) => callGroup(gid, m, p, b, user, origin),
        listGroups: async () => (await summaries(user, origin)).map((s) => s.group),
      });
    }

    // ---- invite landing ----
    const jm = path.match(/^\/j\/([A-Za-z0-9]{6})$/);
    if (jm) {
      const g = await D.groupByCode(jm[1]);
      return new Response(landing(g, jm[1].toUpperCase()), { status: g ? 200 : 404, headers: { 'content-type': 'text/html; charset=utf-8' } });
    }

    // ---- web client ----
    if (method === 'GET' && deps.staticFile) {
      const res = await deps.staticFile(path);
      if (res) return res;
    }
    return err('Not found', 404);
  }

  return { handle, authorizeSocket, callGroup };
}

function landing(g, code) {
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const title = g ? `Join ${esc(g.emoji)} ${esc(g.name)} on Shout` : 'Invite not found';
  return `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#F7F4EF;color:#1B1712;font:17px/1.45 -apple-system,system-ui,sans-serif;padding:24px;box-sizing:border-box}
.c{max-width:360px;width:100%;text-align:center}.w{font:800 44px ui-rounded,-apple-system,system-ui;letter-spacing:-.03em;color:#FF5A1F}
.code{font:800 34px ui-monospace,monospace;letter-spacing:.18em;background:#fff;border:1px solid #E4DDD2;border-radius:18px;padding:14px;margin:18px 0}
a{display:block;padding:15px;border-radius:14px;background:#FF5A1F;color:#fff;text-decoration:none;font-weight:700;margin-top:10px}a.g{background:#EFEAE2;color:#1B1712}</style></head>
<body><div class="c"><div class="w">Shout</div>${g ? `<h2>${esc(g.emoji)} ${esc(g.name)}</h2><p>You've been invited. Open the app and join with this code:</p><div class="code">${code}</div>
<a href="shout://join/${code}">Open the Shout app</a><a class="g" href="/#/join/${code}">Use Shout on the web</a>` : '<p>That invite code doesn\'t match a group. Ask for a fresh link.</p>'}</div></body></html>`;
}

export { Sandbox };
