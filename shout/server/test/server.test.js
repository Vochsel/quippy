// End-to-end: a real server on a random port, three friends, the golf and
// weekly-video spaces, live sockets, agents over MCP, media, schedules.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import WebSocket from 'ws';
import { startServer } from '../node/index.js';

let srv, dir;
const env = { SHOUT_SECRET: 'test-secret', LLM_PROVIDER: 'none' };

async function api(method, path, { token, body, raw, headers = {} } = {}) {
  const res = await fetch(`${srv.url}${path}`, {
    method,
    headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(body !== undefined ? { 'content-type': 'application/json' } : {}), ...headers },
    body: raw ?? (body !== undefined ? JSON.stringify(body) : undefined),
  });
  const text = await res.text();
  let data;
  try { data = JSON.parse(text); } catch { data = text; }
  return { status: res.status, data, headers: res.headers };
}

function socket(query) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`${srv.url.replace('http', 'ws')}/ws?${query}`);
    const inbox = [];
    const waiters = [];
    ws.on('message', (d) => {
      const m = JSON.parse(String(d));
      inbox.push(m);
      for (const w of [...waiters]) if (w.pred(m)) { waiters.splice(waiters.indexOf(w), 1); w.resolve(m); }
    });
    ws.on('error', reject);
    const wait = (pred, ms = 3000) => {
      const hit = inbox.find(pred);
      if (hit) { inbox.splice(inbox.indexOf(hit), 1); return Promise.resolve(hit); }
      return new Promise((res, rej) => {
        const w = { pred, resolve: (m) => { inbox.splice(inbox.indexOf(m), 1); res(m); } };
        waiters.push(w);
        setTimeout(() => rej(new Error('timeout waiting for message')), ms);
      });
    };
    let n = 0;
    const call = (msg) => {
      const clientId = `c${++n}`;
      ws.send(JSON.stringify({ ...msg, clientId }));
      return wait((m) => m.t === 'ack' && m.clientId === clientId);
    };
    ws.on('open', () => resolve({ ws, wait, call, inbox }));
  });
}

before(async () => {
  dir = mkdtempSync(join(tmpdir(), 'shout-test-'));
  srv = await startServer({ port: 0, dataDir: dir, env, quiet: true });
});
after(async () => {
  await srv.close();
  rmSync(dir, { recursive: true, force: true });
});

const T = {};

test('register three friends and make a group with golf + weekly video', async () => {
  for (const name of ['Ben', 'Sam', 'Mick']) {
    const r = await api('POST', '/api/auth/register', { body: { name } });
    assert.equal(r.status, 200);
    T[name] = r.data;
  }
  const g = await api('POST', '/api/groups', { token: T.Ben.token, body: { name: 'The Boys', emoji: '🍻', starters: ['golf', 'weekly-video'] } });
  assert.equal(g.status, 200, JSON.stringify(g.data));
  T.group = g.data.group;
  assert.equal(T.group.spaces.length, 3);
  assert.deepEqual(T.group.spaces.map((s) => s.kind), ['lounge', 'space', 'space']);
  T.lounge = T.group.spaces[0].id;
  T.golf = T.group.spaces.find((s) => s.appId === 'golf').id;
  T.video = T.group.spaces.find((s) => s.appId === 'weekly-video').id;
  for (const n of ['Sam', 'Mick']) {
    const j = await api('POST', '/api/groups/join', { token: T[n].token, body: { code: T.group.inviteCode.toLowerCase() } });
    assert.equal(j.status, 200);
  }
  const bad = await api('POST', '/api/groups/join', { token: T.Sam.token, body: { code: 'ZZZZZZ' } });
  assert.equal(bad.status, 404);
  const me = await api('GET', '/api/me', { token: T.Mick.token });
  assert.equal(me.data.groups[0].memberCount, 3);
});

test('auth is enforced', async () => {
  assert.equal((await api('GET', '/api/me')).status, 401);
  assert.equal((await api('GET', '/api/me', { token: 'nope.nope' })).status, 401);
  const stranger = (await api('POST', '/api/auth/register', { body: { name: 'Stranger' } })).data;
  assert.equal((await api('GET', `/api/groups/${T.group.id}`, { token: stranger.token })).status, 403);
});

test('live socket: snapshot, chat, presence, golf actions broadcast to everyone', async () => {
  const ben = await socket(`group=${T.group.id}&token=${T.Ben.token}`);
  const sam = await socket(`group=${T.group.id}&token=${T.Sam.token}`);
  const snap = await ben.wait((m) => m.t === 'snapshot');
  assert.equal(snap.members.length, 3);
  assert.ok(snap.spaces.find((s) => s.id === T.golf).app.tools.some((t) => t.name === 'plan_round'));
  assert.equal(snap.states[T.golf].summary, 'No round planned');
  await sam.wait((m) => m.t === 'snapshot');

  const sent = await sam.call({ t: 'send', spaceId: T.lounge, text: 'golf saturday?' });
  assert.equal(sent.ok, true);
  const got = await ben.wait((m) => m.t === 'message' && m.message.text === 'golf saturday?');
  assert.equal(got.message.userId, T.Sam.user.id);

  const when = Date.now() + 3 * 86400000;
  const planned = await ben.call({ t: 'act', spaceId: T.golf, action: 'plan_round', params: { when, course: 'Moore Park', note: 'Carts booked' } });
  assert.equal(planned.ok, true, planned.error);
  const st = await sam.wait((m) => m.t === 'state' && m.spaceId === T.golf);
  assert.match(st.state.summary, /Moore Park · 1 in/);
  // times are shown in the group's time zone (Australia/Sydney by default)
  const local = new Date(when).toLocaleTimeString('en-AU', { timeZone: 'Australia/Sydney', hour: 'numeric', minute: '2-digit', hour12: true }).replace(/\s/g, '').toLowerCase();
  assert.ok(st.state.summary.toLowerCase().includes(local), `${st.state.summary} should include ${local}`);
  assert.equal(st.state.attention.filter((a) => a.userId !== T.Ben.user.id).length, 2);
  const announce = await sam.wait((m) => m.t === 'message' && m.message.kind === 'event' && /planned golf/.test(m.message.text));
  assert.equal(announce.message.spaceId, T.lounge);
  assert.equal(announce.message.ref, T.golf);

  const rejected = await sam.call({ t: 'act', spaceId: T.golf, action: 'score', params: { hole: 1, strokes: 4 } });
  assert.equal(rejected.ok, false);
  assert.match(rejected.error, /No round is live/);
  const badParams = await sam.call({ t: 'act', spaceId: T.golf, action: 'rsvp', params: { answer: 'perhaps' } });
  assert.equal(badParams.ok, false);
  assert.match(badParams.error, /must be one of/);

  const rsvp = await sam.call({ t: 'act', spaceId: T.golf, action: 'rsvp', params: { answer: 'in' } });
  assert.equal(rsvp.ok, true);
  assert.match(rsvp.result.summary, /2 in/);
  ben.ws.close(); sam.ws.close();
});

test('home shows only my attention items, with quick actions that work', async () => {
  const home = await api('GET', '/api/home', { token: T.Mick.token });
  assert.equal(home.status, 200);
  const golf = home.data.attention.find((a) => a.spaceId === T.golf);
  assert.ok(golf, 'Mick should be asked about golf');
  assert.equal(golf.userId, T.Mick.user.id);
  const qa = golf.actions.find((a) => a.label === "I'm in");
  const r = await api('POST', `/api/groups/${T.group.id}/spaces/${T.golf}/act`, { token: T.Mick.token, body: { action: qa.name, params: qa.params } });
  assert.equal(r.status, 200, JSON.stringify(r.data));
  const after = await api('GET', '/api/home', { token: T.Mick.token });
  assert.ok(!after.data.attention.some((a) => a.spaceId === T.golf));
  // Ben's turn for the weekly video shows up for Ben only
  const benHome = await api('GET', '/api/home', { token: T.Ben.token });
  assert.ok(benHome.data.attention.some((a) => a.spaceId === T.video));
  assert.ok(!after.data.attention.some((a) => a.spaceId === T.video));
});

test('a full golf round over HTTP: start, score, finish, ladder', async () => {
  const act = (who, action, params) => api('POST', `/api/groups/${T.group.id}/spaces/${T.golf}/act`, { token: T[who].token, body: { action, params } });
  assert.equal((await act('Ben', 'start_round', {})).status, 200);
  for (let h = 1; h <= 18; h++) {
    assert.equal((await act('Ben', 'score', { hole: h, strokes: 4 })).status, 200);
    assert.equal((await act('Sam', 'score', { hole: h, strokes: 5 })).status, 200);
    assert.equal((await act('Sam', 'score', { hole: h, strokes: 6, player: T.Mick.user.id })).status, 200);
  }
  const fin = await act('Mick', 'finish_round', {});
  assert.equal(fin.status, 200);
  assert.equal(fin.data.state.state.rounds[0].winner, T.Ben.user.id);
  assert.match(fin.data.state.summary, /Last: Ben won at Moore Park/);
});

test('weekly video: only the holder can post; posting moves the turn and schedules reminders', async () => {
  const act = (who, action, params) => api('POST', `/api/groups/${T.group.id}/spaces/${T.video}/act`, { token: T[who].token, body: { action, params } });
  const no = await act('Sam', 'post_video', { url: `${srv.url}/media/x.mp4` });
  assert.equal(no.status, 409);
  assert.match(no.data.error, /Ben's turn/);
  // media upload
  const bytes = new Uint8Array(4096).map((_, i) => i % 256);
  const up = await api('POST', `/api/media?group=${T.group.id}`, { token: T.Ben.token, raw: bytes, headers: { 'content-type': 'video/mp4' } });
  assert.equal(up.status, 200, JSON.stringify(up.data));
  assert.equal(up.data.type, 'video');
  const range = await fetch(up.data.url, { headers: { range: 'bytes=10-19' } });
  assert.equal(range.status, 206);
  assert.deepEqual([...new Uint8Array(await range.arrayBuffer())], [10, 11, 12, 13, 14, 15, 16, 17, 18, 19]);
  const notMember = (await api('POST', '/api/auth/register', { body: { name: 'Lurker' } })).data;
  assert.equal((await api('POST', `/api/media?group=${T.group.id}`, { token: notMember.token, raw: bytes, headers: { 'content-type': 'video/mp4' } })).status, 403);

  const ok = await act('Ben', 'post_video', { url: up.data.url, caption: 'Monday at work' });
  assert.equal(ok.status, 200, JSON.stringify(ok.data));
  assert.match(ok.data.state.summary, /^Sam's turn/);
  const engine = srv.engines.get(T.group.id);
  const jobs = engine.meta.jobs.filter((j) => j.spaceId === T.video);
  assert.deepEqual(jobs.map((j) => j.action).sort(), ['deadline', 'remind']);
  // the deadline passes: Sam missed, Mick is up
  for (const j of jobs) j.at = Date.now() - 1;
  engine.runDue();
  const st = await api('GET', `/api/groups/${T.group.id}/spaces/${T.video}/state`, { token: T.Mick.token });
  assert.match(st.data.summary, /^Mick's turn/);
  assert.deepEqual(st.data.state.history.map((x) => x.status), ['missed', 'posted']);
  assert.equal(engine.meta.jobs.filter((j) => j.spaceId === T.video).length, 2, 'new turn re-armed its reminders');
});

test('pinned page: view URL renders the app with SDK and CSP; the page socket is scoped', async () => {
  const v = await api('POST', `/api/groups/${T.group.id}/spaces/${T.golf}/view`, { token: T.Sam.token, body: { theme: 'dark', inset: 150 } });
  assert.equal(v.status, 200);
  const page = await fetch(v.data.url);
  assert.equal(page.status, 200);
  assert.match(page.headers.get('content-security-policy'), /connect-src 'self'/);
  const html = await page.text();
  assert.match(html, /<script src="\/sdk\.js"><\/script>/);
  assert.match(html, /--inset:150px/);
  assert.match(html, /#12100E/);
  const sdk = await fetch(`${srv.url}/sdk.js`);
  assert.match(await sdk.text(), /window\.shout/);

  const token = new URL(v.data.url).searchParams.get('t');
  const pageSock = await socket(`group=${T.group.id}&view=${encodeURIComponent(token)}`);
  const snap = await pageSock.wait((m) => m.t === 'snapshot');
  assert.equal(snap.spaces.length, 1);
  assert.deepEqual(Object.keys(snap.messages), []);
  const chat = await pageSock.call({ t: 'send', spaceId: T.lounge, text: 'sneaky' });
  assert.equal(chat.ok, false, 'pages cannot chat');
  const a = await pageSock.call({ t: 'act', spaceId: T.video, action: 'set_format', params: { format: 'stroke' } });
  assert.equal(a.ok, true, 'acts go to the page\'s own space regardless of spaceId');
  assert.equal(a.result.state.format, 'stroke');
  pageSock.ws.close();
  const expired = await fetch(`${srv.url}/v/${T.group.id}/${T.golf}?t=bad.token`);
  assert.equal(expired.status, 401);
});

test('MCP: an agent lists groups, reads the app, runs an action and chats', async () => {
  const rpc = async (method, params, id = 1) => (await api('POST', '/mcp', { token: T.Sam.token, body: { jsonrpc: '2.0', id, method, params } })).data;
  const init = await rpc('initialize', { protocolVersion: '2025-06-18' });
  assert.equal(init.result.serverInfo.name, 'shout');
  const tools = await rpc('tools/list', {});
  assert.ok(tools.result.tools.some((t) => t.name === 'run_action'));
  const groups = await rpc('tools/call', { name: 'list_groups', arguments: {} });
  assert.equal(groups.result.structuredContent.groups[0].name, 'The Boys');
  const app = await rpc('tools/call', { name: 'get_app', arguments: { group_id: T.group.id, space_id: T.golf } });
  assert.ok(app.result.structuredContent.tools.find((t) => t.name === 'plan_round').params.properties.when);
  const ran = await rpc('tools/call', { name: 'run_action', arguments: { group_id: T.group.id, space_id: T.golf, action: 'plan_round', params: { when: Date.now() + 86400000 * 5, course: 'Eastlake' } } });
  assert.equal(ran.result.isError, false, JSON.stringify(ran.result.content));
  assert.match(ran.result.structuredContent.state.summary, /Eastlake/);
  const bad = await rpc('tools/call', { name: 'run_action', arguments: { group_id: T.group.id, space_id: T.golf, action: 'nope' } });
  assert.equal(bad.result.isError, true);
  const sent = await rpc('tools/call', { name: 'send_message', arguments: { group_id: T.group.id, space_id: T.lounge, text: 'booked Eastlake via my agent' } });
  assert.equal(sent.result.isError, false);
  const read = await rpc('tools/call', { name: 'read_messages', arguments: { group_id: T.group.id, space_id: T.lounge, limit: 5 } });
  assert.ok(read.result.structuredContent.messages.some((m) => m.text === 'booked Eastlake via my agent'));
  const note = await api('POST', '/mcp', { token: T.Sam.token, body: { jsonrpc: '2.0', method: 'notifications/initialized' } });
  assert.equal(note.status, 202);
});

test('whispers without an AI configured explain how to use actions', async () => {
  const r = await api('POST', `/api/groups/${T.group.id}/spaces/${T.golf}/ask`, { token: T.Ben.token, body: { text: 'put me down for 5 on the 3rd' } });
  assert.equal(r.status, 200);
  assert.match(r.data.whisper.text, /AI isn't set up/);
  const shared = await api('POST', `/api/groups/${T.group.id}/spaces/${T.golf}/share`, { token: T.Ben.token, body: { whisperId: r.data.whisper.id } });
  assert.equal(shared.data.message.kind, 'ai');
  assert.equal(shared.data.message.sharedBy, T.Ben.user.id);
  const drafts = await api('POST', `/api/groups/${T.group.id}/drafts`, { token: T.Ben.token, body: { prompt: 'footy tipping' } });
  assert.equal(drafts.status, 503);
});

test('plain chat spaces, history paging, renames and the catalogue', async () => {
  const s = await api('POST', `/api/groups/${T.group.id}/spaces`, { token: T.Sam.token, body: { name: 'Japan trip', emoji: '🗾' } });
  assert.equal(s.status, 200);
  assert.equal(s.data.space.app, null);
  for (let i = 0; i < 60; i++) await api('POST', `/api/groups/${T.group.id}/spaces/${s.data.space.id}/messages`, { token: T.Sam.token, body: { text: `msg ${i}` } });
  const page1 = await api('GET', `/api/groups/${T.group.id}/spaces/${s.data.space.id}/messages?limit=50`, { token: T.Ben.token });
  assert.equal(page1.data.messages.length, 50);
  assert.equal(page1.data.hasMore, true);
  const page2 = await api('GET', `/api/groups/${T.group.id}/spaces/${s.data.space.id}/messages?limit=50&before=${page1.data.messages[0].seq}`, { token: T.Ben.token });
  assert.equal(page2.data.messages.length, 10);
  assert.equal(page2.data.hasMore, false);
  const me = await api('PATCH', '/api/me', { token: T.Sam.token, body: { name: 'Sammy' } });
  assert.equal(me.data.user.name, 'Sammy');
  const snap = await api('GET', `/api/groups/${T.group.id}`, { token: T.Ben.token });
  assert.ok(snap.data.members.some((m) => m.name === 'Sammy'));
  const cat = await api('GET', '/api/apps');
  assert.deepEqual(cat.data.apps.map((a) => a.id).sort(), ['golf', 'weekly-video']);
  const land = await fetch(`${srv.url}/j/${T.group.inviteCode}`);
  assert.match(await land.text(), /The Boys/);
});

test('late joiners enter the video rotation at once; leaving removes them', async () => {
  const tash = (await api('POST', '/api/auth/register', { body: { name: 'Tash' } })).data;
  await api('POST', '/api/groups/join', { token: tash.token, body: { code: T.group.inviteCode } });
  const st = await api('GET', `/api/groups/${T.group.id}/spaces/${T.video}/state`, { token: tash.token });
  assert.ok(st.data.state.order.includes(tash.user.id), 'joined the rotation on join');
  const left = await api('POST', `/api/groups/${T.group.id}/leave`, { token: tash.token });
  assert.equal(left.status, 200);
  assert.equal((await api('GET', `/api/groups/${T.group.id}`, { token: tash.token })).status, 403);
  const after = await api('GET', `/api/groups/${T.group.id}/spaces/${T.video}/state`, { token: T.Ben.token });
  assert.ok(!after.data.state.order.includes(tash.user.id), 'left the rotation on leave');
  const me = await api('GET', '/api/me', { token: tash.token });
  assert.equal(me.data.groups.length, 0);
});

test('state survives a restart', async () => {
  const before = (await api('GET', `/api/groups/${T.group.id}/spaces/${T.golf}/state`, { token: T.Ben.token })).data;
  await srv.close();
  srv = await startServer({ port: 0, dataDir: dir, env, quiet: true });
  const after = (await api('GET', `/api/groups/${T.group.id}/spaces/${T.golf}/state`, { token: T.Ben.token })).data;
  assert.deepEqual(after, before);
  const msgs = await api('GET', `/api/groups/${T.group.id}/spaces/${T.lounge}/messages`, { token: T.Ben.token });
  assert.ok(msgs.data.messages.some((m) => m.text === 'golf saturday?'));
});
