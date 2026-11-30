// HTTP routes that belong to one group (run next to its engine: in-process on
// Node, inside the group's Durable Object on Cloudflare). The caller has already
// verified who is asking and passes it as `id`:
//   { user: User|null, view: {userId, groupId, spaceId}|null, origin }
import { json, err, readJson, HttpError } from './util.js';
import { viewToken } from './tokens.js';
import { renderPage, pageHeaders } from './sdk.js';
import { BUILTIN_APPS } from './builtin-apps.gen.js';

export async function viewUrl(engine, { origin, userId, spaceId, theme, inset }) {
  const token = await viewToken(engine.config.secret, { userId, groupId: engine.gid, spaceId });
  const q = new URLSearchParams({ t: token, theme: theme === 'dark' ? 'dark' : 'light', inset: String(Math.max(0, Math.round(Number(inset) || 0))) });
  return { url: `${origin}/v/${engine.gid}/${spaceId}?${q}`, expiresAt: Date.now() + 12 * 3600 * 1000 };
}

export async function handleGroupRequest(engine, request, id) {
  try {
    return await route(engine, request, id);
  } catch (e) {
    if (e instanceof HttpError) return err(e.message, e.status);
    engine.log.error?.(e);
    return err('Something went wrong on our side', 500);
  }
}

async function route(engine, request, id) {
  const url = new URL(request.url);
  const parts = url.pathname.split('/').filter(Boolean);
  const method = request.method;

  // ----- internal (called by the front router only) -----
  if (parts[0] === 'internal') {
    const body = method === 'GET' ? {} : await readJson(request);
    if (parts[1] === 'init' && method === 'POST') return json(engine.init(body));
    if (!engine.exists) return err('No such group', 404);
    if (parts[1] === 'member' && method === 'POST') return json(engine.upsertMember(body.user, body.role || 'member'));
    if (parts[1] === 'summary') return json(engine.summaryFor(url.searchParams.get('user')));
    if (parts[1] === 'leave' && method === 'POST') return json(engine.removeMember(body.userId));
    return err('Not found', 404);
  }

  if (!engine.exists) return err('No such group', 404);
  if (id.origin) engine.lastOrigin = id.origin;

  // ----- pinned page -----
  if (parts[0] === 'v') {
    const sid = parts[2];
    if (!id.view || id.view.groupId !== engine.gid || id.view.spaceId !== sid) return err('This link has expired — reopen the space', 401);
    const def = engine.pageFor(sid);
    const html = renderPage(def, {
      groupId: engine.gid, spaceId: sid, token: url.searchParams.get('t'),
      theme: url.searchParams.get('theme'), inset: url.searchParams.get('inset'), preview: sid.startsWith('d_'),
    });
    return new Response(html, { headers: pageHeaders(id.origin) });
  }

  // ----- /api/groups/:gid/... -----
  const user = id.user;
  if (!user || !engine.isMember(user.id)) return err("You're not in this group", 403);
  const me = engine.member(user.id);
  const rest = parts.slice(3); // after api/groups/:gid
  const body = ['POST', 'PATCH', 'PUT'].includes(method) ? await readJson(request) : {};

  if (rest.length === 0) {
    if (method === 'GET') return json(engine.snapshot(user.id));
    if (method === 'PATCH') return json({ group: engine.updateGroup(body) });
  }

  if (rest[0] === 'spaces') {
    if (rest.length === 1 && method === 'POST') return json({ space: engine.createSpace(me, body) });
    const sid = rest[1];
    const what = rest[2];
    if (!what && method === 'PATCH') return json({ space: engine.updateSpace(me, sid, body) });
    if (what === 'messages' && method === 'GET') return json(engine.history(sid, url.searchParams.get('before'), url.searchParams.get('limit')));
    if (what === 'messages' && !rest[3] && method === 'POST') return json({ message: engine.postMessage(me, sid, body) });
    if (what === 'state' && method === 'GET') return json(engine.stateOf(sid));
    if (what === 'tools' && method === 'GET') {
      const s = engine.publicSpace(engine.space(sid) || (() => { throw new HttpError('No such space', 404); })());
      return json({ tools: s.app?.tools || [], state: engine.stateOf(sid) });
    }
    if (what === 'act' && method === 'POST') {
      if (!body.action) throw new HttpError('action is required');
      return json({ ok: true, state: engine.act(me, sid, String(body.action), body.params || {}) });
    }
    if (what === 'ask' && method === 'POST') return json({ whisper: await engine.ask(me, sid, body.text) });
    if (what === 'share' && method === 'POST') return json({ message: engine.share(me, body.whisperId) });
    if (what === 'view' && method === 'POST') {
      engine.pageFor(sid);
      return json(await viewUrl(engine, { origin: id.origin, userId: user.id, spaceId: sid, theme: body.theme, inset: body.inset }));
    }
    if (what === 'mute' && method === 'POST') { engine.setMuted(user.id, sid, !!body.muted); return json({ ok: true }); }
    if (what === 'source' && method === 'GET') return json(engine.sourceOf(sid));
    if (what === 'messages' && rest[3] && rest[4] === 'react' && method === 'POST') return json({ message: engine.react(user.id, sid, rest[3], body.emoji) });
    if (what === 'messages' && rest[3] && rest[4] === 'press' && method === 'POST') return json({ message: await engine.press(me, sid, rest[3], String(body.buttonId || '')) });
  }

  // ----- the group agent -----
  if (rest[0] === 'agent') {
    if (!engine.agent) throw new HttpError('No agent on this server', 404);
    if (rest.length === 1 && method === 'GET') return json({ agent: engine.agent.publicSettings() });
    if (rest.length === 1 && method === 'PATCH') return json({ agent: engine.agent.update(body) });
    if (rest[1] === 'tasks' && method === 'GET') return json({ tasks: engine.agent.listTasks() });
    if (rest[1] === 'tasks' && rest[2] && method === 'DELETE') return json(engine.agent.cancelTask(rest[2]));
    if (rest[1] === 'tasks' && rest[2] && rest[3] === 'run' && method === 'POST') { engine.agent.runTaskNow(rest[2]); return json({ ok: true }); }
    if (rest[1] === 'activity' && method === 'GET') return json({ activity: engine.agent.activity() });
  }
  if (rest[0] === 'secrets') {
    if (!engine.agent) throw new HttpError('No agent on this server', 404);
    if (rest.length === 1 && method === 'GET') return json({ secrets: engine.agent.listSecrets() });
    if (rest.length === 1 && method === 'POST') return json(await engine.agent.addSecret(me, body));
    if (rest[1] && method === 'DELETE') return json(engine.agent.removeSecret(rest[1]));
  }
  if (rest[0] === 'apps' && method === 'GET') {
    const group = engine.meta.spaces.filter((x) => !x.archived && engine.apps.get(x.id)?.def.source === 'generated')
      .map((x) => { const d = engine.apps.get(x.id).def; return { spaceId: x.id, name: d.name, emoji: d.emoji, description: d.description, version: d.version }; });
    const templates = BUILTIN_APPS.map((a) => ({ id: a.id, name: a.name, emoji: a.emoji, version: a.version, description: a.description, source: 'builtin' }));
    return json({ templates, group });
  }

  if (rest[0] === 'drafts') {
    if (rest.length === 1 && method === 'POST') {
      const d = await engine.createDraft(me, body);
      return json({ draft: await draftOut(engine, d, id, body) });
    }
    const did = rest[1];
    if (rest.length === 2 && method === 'GET') return json({ draft: await draftOut(engine, engine.loadDraft(did), id, {}) });
    if (rest[2] === 'publish' && method === 'POST') return json({ space: engine.publishDraft(me, did, body) });
  }

  return err('Not found', 404);
}

async function draftOut(engine, d, id, body) {
  const out = engine.draftPublic(d, id.origin);
  delete out.origin;
  try {
    out.previewUrl = (await viewUrl(engine, { origin: id.origin, userId: id.user.id, spaceId: d.id, theme: body.theme, inset: body.inset })).url;
  } catch { out.previewUrl = null; }
  return out;
}
