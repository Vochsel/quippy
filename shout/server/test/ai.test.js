// Bots playtest every built-in app, and the AI pipeline (whisper → actions,
// build → playtest → preview → publish) runs against a fake model server.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { startServer } from '../node/index.js';
import { Sandbox, nodeQuickJS } from '../core/sandbox.js';
import { playtest } from '../core/ai.js';
import { BUILTIN_APPS } from '../core/builtin-apps.gen.js';

const FAKE_APP = String.raw`<app>
name: Footy tips
emoji: 🏉
description: Weekly footy tipping with a ladder.
</app>
<logic>
define({
  name: 'Footy tips', emoji: '🏉', description: 'Weekly tipping.',
  initialState: function (ctx) { return { round: 1, tips: {}, points: {} }; },
  actions: {
    tip: { title: 'Tip', chip: true, description: 'Pick a team for this round.',
      params: { type: 'object', properties: { team: { type: 'string', enum: ['Swans', 'Giants'], title: 'Team' } }, required: ['team'] },
      run: function (state, p, ctx) { state.tips[ctx.actor.id] = p.team; } },
    result: { title: 'Enter result', description: 'Who won this round.',
      params: { type: 'object', properties: { winner: { type: 'string', enum: ['Swans', 'Giants'] } }, required: ['winner'] },
      run: function (state, p, ctx) {
        for (var id in state.tips) if (state.tips[id] === p.winner) state.points[id] = (state.points[id] || 0) + 1;
        state.tips = {}; state.round++;
        ctx.announce('🏉 Round done — ' + p.winner + ' won');
      } }
  },
  summary: function (state, ctx) { return 'Round ' + state.round + ' · ' + Object.keys(state.tips).length + ' tipped'; },
  attention: function (state, ctx) { return ctx.members.filter(function (m) { return !state.tips[m.id]; }).map(function (m) { return { userId: m.id, text: 'Get your tip in', due: null, actions: [] }; }); }
});
</logic>
<html>
<!doctype html><html><head><style>body{padding-bottom:var(--inset)}</style></head><body><div id="a"></div>
<script>shout.subscribe(function (s) { document.getElementById('a').textContent = 'Round ' + s.round; });</script></body></html>
</html>`;

const BROKEN_APP = FAKE_APP.replace("state.tips[ctx.actor.id] = p.team;", 'state.tips[ctx.actor.id] = p.team; null.boom();');

let fake, fakeUrl, srv, dir;
const calls = [];

before(async () => {
  let builds = 0;
  fake = http.createServer(async (req, res) => {
    let body = '';
    for await (const c of req) body += c;
    const j = JSON.parse(body);
    calls.push(j);
    const sys = j.messages[0].content;
    let content;
    if (sys.includes('You build tiny live apps')) {
      builds++;
      // first build is broken so the repair round is exercised
      content = builds === 1 ? BROKEN_APP : FAKE_APP;
    } else if (j.tools) {
      // whisper with native tool calling: first call the rsvp tool, then reply
      if (j.messages.at(-1).role === 'tool') content = "Done — you're in for golf.";
      else {
        const tool = j.tools.find((t) => t.function.name.endsWith('_rsvp') && t.function.description.includes('Golf'));
        res.writeHead(200, { 'content-type': 'application/json' });
        return res.end(JSON.stringify({ choices: [{ message: { content: null, tool_calls: [{ id: 'call_1', type: 'function', function: { name: tool.function.name, arguments: JSON.stringify({ answer: 'in' }) } }] }, finish_reason: 'tool_calls' }] }));
      }
    }
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ choices: [{ message: { content }, finish_reason: 'stop' }] }));
  });
  await new Promise((r) => fake.listen(0, r));
  fakeUrl = `http://localhost:${fake.address().port}/v1`;
  dir = mkdtempSync(join(tmpdir(), 'shout-ai-'));
  srv = await startServer({ port: 0, dataDir: dir, quiet: true, env: { SHOUT_SECRET: 's', LLM_BASE_URL: fakeUrl, LLM_MODEL: 'fake', LLM_SMART_MODEL: 'fake-smart' } });
});
after(async () => {
  await srv.close();
  fake.close();
  rmSync(dir, { recursive: true, force: true });
});

async function api(method, path, token, body) {
  const res = await fetch(`${srv.url}${path}`, { method, headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' }, body: body ? JSON.stringify(body) : undefined });
  return { status: res.status, data: await res.json() };
}

test('bots can play every built-in app without crashing', async () => {
  const sb = new Sandbox(nodeQuickJS);
  await sb.ready();
  const members = [{ id: 'u_a', name: 'Ben' }, { id: 'u_b', name: 'Sam' }, { id: 'u_c', name: 'Mick' }, { id: 'u_d', name: 'Tash' }];
  for (const app of BUILTIN_APPS) {
    const r = playtest(sb, app.logic, members, { moves: 400 });
    assert.equal(r.ok, true, `${app.id}: ${r.errors.join(' | ')}`);
    assert.ok(r.successes > 20, `${app.id}: only ${r.successes} successful moves`);
  }
});

test('sandbox stops runaway and hostile logic', async () => {
  const sb = new Sandbox(nodeQuickJS);
  await sb.ready();
  const loop = "define({ initialState: function(){ return {}; }, actions: { spin: { params: {type:'object',properties:{}}, run: function(){ while(true){} } } }, summary: function(){ return ''; } });";
  const ctx = { actor: { id: 'u', name: 'U' }, members: [], now: Date.now(), tz: 'UTC', tzOffsetMinutes: 0, seed: 1 };
  assert.throws(() => sb.act(loop, {}, 'spin', {}, ctx), /too long/);
  const big = "define({ initialState: function(){ return {}; }, actions: { grow: { params: {type:'object',properties:{}}, run: function(s){ s.x = new Array(400000).join('x'); } } }, summary: function(){ return ''; } });";
  assert.throws(() => sb.act(big, {}, 'grow', {}, ctx), /too big|memory/);
  const sneaky = "define({ initialState: function(){ return { t: typeof fetch + typeof require + typeof process }; }, actions: {}, summary: function(){ return ''; } });";
  assert.equal(sb.init(sneaky, ctx).state.t, 'undefinedundefinedundefined');
});

test('whisper runs actions for the asker from the lounge', async () => {
  const ben = (await (await fetch(`${srv.url}/api/auth/register`, { method: 'POST', body: JSON.stringify({ name: 'Ben' }) })).json());
  const sam = (await (await fetch(`${srv.url}/api/auth/register`, { method: 'POST', body: JSON.stringify({ name: 'Sam' }) })).json());
  const g = (await api('POST', '/api/groups', ben.token, { name: 'Crew', starters: ['golf'] })).data.group;
  await api('POST', '/api/groups/join', sam.token, { code: g.inviteCode });
  const golf = g.spaces.find((s) => s.appId === 'golf').id;
  const lounge = g.spaces.find((s) => s.kind === 'lounge').id;
  await api('POST', `/api/groups/${g.id}/spaces/${golf}/act`, ben.token, { action: 'plan_round', params: { when: Date.now() + 86400000 * 2, course: 'Moore Park' } });
  const w = await api('POST', `/api/groups/${g.id}/spaces/${lounge}/ask`, sam.token, { text: 'put me in for golf' });
  assert.equal(w.status, 200, JSON.stringify(w.data));
  assert.equal(w.data.whisper.actions[0].ok, true, JSON.stringify(w.data.whisper.actions));
  assert.equal(w.data.whisper.text, "Done — you're in for golf.");
  const st = await api('GET', `/api/groups/${g.id}/spaces/${golf}/state`, sam.token);
  assert.equal(st.data.state.next.rsvp[sam.user.id], 'in');
  globalThis.__crew = { ben, sam, g, golf };
});

test('build an app: broken first try is repaired, previewed, then published as a space', async () => {
  const { ben, g } = globalThis.__crew;
  const r = await api('POST', `/api/groups/${g.id}/drafts`, ben.token, { prompt: 'footy tipping for the boys' });
  assert.equal(r.status, 200, JSON.stringify(r.data));
  const d = r.data.draft;
  assert.equal(d.name, 'Footy tips');
  assert.equal(d.playtest.ok, true, d.playtest.errors.join(' | '));
  assert.deepEqual(d.tools.map((t) => t.name), ['tip', 'result']);
  const buildCalls = calls.filter((c) => c.messages[0].content.includes('You build tiny live apps'));
  assert.equal(buildCalls.length, 2, 'one repair round');
  assert.equal(buildCalls[0].model, 'fake-smart');
  assert.match(buildCalls[1].messages.at(-1).content, /boom|null/);
  // preview page renders with its own sandbox state
  const page = await fetch(d.previewUrl);
  assert.equal(page.status, 200);
  assert.match(await page.text(), /shout\.subscribe/);
  // publish as a new space
  const pub = await api('POST', `/api/groups/${g.id}/drafts/${d.id}/publish`, ben.token, {});
  assert.equal(pub.status, 200, JSON.stringify(pub.data));
  assert.equal(pub.data.space.app.source, 'generated');
  const sid = pub.data.space.id;
  const tip = await api('POST', `/api/groups/${g.id}/spaces/${sid}/act`, ben.token, { action: 'tip', params: { team: 'Swans' } });
  assert.equal(tip.status, 200);
  assert.equal(tip.data.state.summary, 'Round 1 · 1 tipped');
  // change the app in place: state is kept, version bumps
  const ch = await api('POST', `/api/groups/${g.id}/drafts`, ben.token, { prompt: 'add a wooden spoon', spaceId: sid });
  const up = await api('POST', `/api/groups/${g.id}/drafts/${ch.data.draft.id}/publish`, ben.token, {});
  assert.equal(up.data.space.id, sid);
  assert.equal(up.data.space.app.version, 2);
  const st = await api('GET', `/api/groups/${g.id}/spaces/${sid}/state`, ben.token);
  assert.equal(st.data.state.tips[ben.user.id], 'Swans');
});
