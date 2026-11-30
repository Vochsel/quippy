// The group agent end to end, with a scripted model and a real headless
// browser against the demo sites: mentions, reactions, offers, the vault,
// research → approval → booking, scheduled tasks, remixing and renaming.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { startServer } from '../node/index.js';
import { startDemoSites } from '../../demo-sites/server.js';
import { nextRun } from '../core/agent.js';

const SECRET = 'MP7654321';
let fake, srv, demo, dir, demoHost;
const bodies = [];
let agentScript = () => ({ content: 'Righto.' });
let ambientScript = () => ({ react: null, offer: null });

const reply = (res, message, finish = 'stop') => { res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ choices: [{ message, finish_reason: finish }] })); };
const call = (name, args) => ({ content: null, tool_calls: [{ id: `c_${Math.random().toString(36).slice(2)}`, type: 'function', function: { name, arguments: JSON.stringify(args) } }] });

// A tiny "computer brain": reads the snapshot and drives the demo golf site.
function computerBrain(body) {
  const user = body.messages.at(-1).content;
  const sys = body.messages[0].content;
  const ref = (re) => (user.match(re) || [])[1];
  const url = (user.match(/^URL: (.*)$/m) || [])[1] || '';
  if (/Blocked by the safety layer/.test(user)) return call('finish', { result: 'Saturday 07:12 is available for 3 at $74 each; booking needs approval.' });
  if (/Booking confirmed/.test(user)) return call('finish', { result: `Booked: ${(user.match(/Reference (MP-\d+)/) || [])[1]}` });
  if (/Mode: ACT/.test(sys) && globalThis.__stopEarly && /\/moorepark\/book/.test((user.match(/^URL: (.*)$/m) || [])[1] || '') && /\(filled\)/.test(user)) { globalThis.__stopEarly = false; return call('finish', { result: 'Filled the form' }); }
  if (/\/moorepark$/.test(url) || /\/moorepark\/$/.test(url)) {
    if (!/value="3"/.test(user) && ref(/(e\d+) \[select\]/)) return call('select', { ref: ref(/(e\d+) \[select\]/), option: '3' });
    return call('click', { ref: ref(/(e\d+) \[button\] "Find tee times"/) });
  }
  if (/tee-times/.test(url)) return call('click', { ref: ref(/(e\d+) \[a\] "Book 07:\d\d"/) });
  if (/\/moorepark\/book/.test(url)) {
    if (!/"Lead player name" value="Ben"/.test(user)) return call('type', { ref: ref(/(e\d+) \[input:text\] "Lead player name/), text: 'Ben' });
    if (!/"Member number[^\n]*\(filled\)/.test(user)) return call('type', { ref: ref(/(e\d+) \[input:password\] "Member number/), text: '{{secret:moorepark_member}}' });
    return call('click', { ref: ref(/(e\d+) \[button\] "Confirm booking"/) });
  }
  return call('fail', { reason: `lost at ${url} (${sys.slice(0, 30)})` });
}

before(async () => {
  fake = http.createServer(async (req, res) => {
    let raw = '';
    for await (const c of req) raw += c;
    const body = JSON.parse(raw);
    bodies.push(raw);
    const sys = body.messages[0].content;
    if (sys.includes('You operate a web browser')) return reply(res, computerBrain(body), 'tool_calls');
    if (sys.includes('You are not being addressed directly')) return reply(res, { content: JSON.stringify(ambientScript(body)) });
    if (sys.includes('You build tiny live apps')) {
      return reply(res, { content: `<app>\nname: Tennis\nemoji: 🎾\ndescription: Tennis ladder.\n</app>\n<logic>\ndefine({ initialState: function () { return { wins: {} }; }, actions: { win: { title: 'I won', chip: true, description: 'Log a win', params: { type: 'object', properties: {} }, run: function (s, p, ctx) { s.wins[ctx.actor.id] = (s.wins[ctx.actor.id] || 0) + 1; } } }, summary: function (s) { return Object.keys(s.wins).length + ' players'; } });\n</logic>\n<html>\n<!doctype html><html><body><div id="a"></div><script>shout.subscribe(function (s) { document.getElementById('a').textContent = JSON.stringify(s); });</script></body></html>\n</html>` });
    }
    if (sys.includes('the AI agent who lives in')) return reply(res, agentScript(body), 'tool_calls');
    return reply(res, { content: '{}' });
  });
  await new Promise((r) => fake.listen(0, r));
  demo = await startDemoSites({ port: 0, host: '127.0.0.1' });
  demoHost = `127.0.0.1:${demo.address().port}`;
  dir = mkdtempSync(join(tmpdir(), 'shout-agent-'));
  srv = await startServer({ port: 0, dataDir: dir, quiet: true, env: {
    SHOUT_SECRET: 'agent-test', LLM_BASE_URL: `http://localhost:${fake.address().port}/v1`, LLM_MODEL: 'fake', LLM_SMART_MODEL: 'fake', LLM_FAST_MODEL: 'fake-fast',
    SHOUT_COMPUTER_ALLOW_PRIVATE: demoHost,
  } });
});
after(async () => { await srv.close(); fake.close(); demo.close(); rmSync(dir, { recursive: true, force: true }); });

async function api(method, path, token, body) {
  const res = await fetch(`${srv.url}${path}`, { method, headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' }, body: body ? JSON.stringify(body) : undefined });
  return { status: res.status, data: await res.json() };
}
const T = {};
const engine = () => srv.engines.get(T.g.id);
const lounge = () => T.g.spaces.find((s) => s.kind === 'lounge').id;
const msgs = async (sid) => (await api('GET', `/api/groups/${T.g.id}/spaces/${sid}/messages?limit=100`, T.ben.token)).data.messages;
const lastUserText = (body) => body.messages.find((m) => m.role === 'user').content;

test('setup: a group with three people', async () => {
  for (const n of ['Ben', 'Sam', 'Mick']) T[n.toLowerCase()] = (await (await fetch(`${srv.url}/api/auth/register`, { method: 'POST', body: JSON.stringify({ name: n }) })).json());
  T.g = (await api('POST', '/api/groups', T.ben.token, { name: 'The Boys' })).data.group;
  for (const n of ['sam', 'mick']) await api('POST', '/api/groups/join', T[n].token, { code: T.g.inviteCode });
  const snap = (await api('GET', `/api/groups/${T.g.id}`, T.ben.token)).data;
  assert.deepEqual(snap.agent, { name: 'Shout', emoji: '✦', mode: 'helpful', busy: null });
});

test('when addressed, the agent answers in the chat', async () => {
  agentScript = () => ({ content: "G'day Sam! Ready when you are." });
  await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages`, T.sam.token, { text: '@shout you there?' });
  await engine().agent.idle();
  const m = (await msgs(lounge())).at(-1);
  assert.equal(m.kind, 'agent');
  assert.equal(m.text, "G'day Sam! Ready when you are.");
  // "give me a shout" is not addressing it
  agentScript = () => { throw new Error('should not run'); };
  ambientScript = () => ({ react: null, offer: null });
  await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages`, T.mick.token, { text: 'give me a shout later' });
  await new Promise((r) => setTimeout(r, 2800));
  await engine().agent.idle();
  assert.equal((await msgs(lounge())).at(-1).text, 'give me a shout later');
});

test('it reacts and offers help, and tapping the offer runs it', async () => {
  ambientScript = (body) => {
    const id = (lastUserText(body).match(/\[(m_[a-z0-9]+)\] Sam: Golf this Saturday/) || [])[1];
    return { react: { message_id: id, emoji: '⛳' }, offer: { text: 'Want me to find tee times Saturday morning?', button: 'Find tee times', task: 'Find tee times at Moore Park on Saturday morning for 3 players' } };
  };
  await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages`, T.sam.token, { text: 'Golf this Saturday? 🏌️' });
  await new Promise((r) => setTimeout(r, 2800));
  await engine().agent.idle();
  const list = await msgs(lounge());
  const sams = list.find((m) => m.text === 'Golf this Saturday? 🏌️');
  assert.deepEqual(sams.reactions, { '⛳': ['agent'] });
  const offer = list.at(-1);
  assert.equal(offer.kind, 'agent');
  assert.deepEqual(offer.buttons.map((b) => b.label), ['Find tee times']);
  let seen = '';
  agentScript = (body) => { seen = lastUserText(body); return { content: 'Looking now.' }; };
  const pressed = await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages/${offer.id}/press`, T.mick.token, { buttonId: 'go' });
  assert.equal(pressed.status, 200, JSON.stringify(pressed.data));
  assert.equal(pressed.data.message.buttons, undefined, 'offer buttons are removed once used');
  await engine().agent.idle();
  assert.match(seen, /Find tee times at Moore Park on Saturday morning for 3 players/);
  // people react too, and toggle off
  const r1 = await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages/${sams.id}/react`, T.ben.token, { emoji: '⛳' });
  assert.deepEqual(r1.data.message.reactions['⛳'].sort(), ['agent', T.ben.user.id].sort());
  const r2 = await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages/${sams.id}/react`, T.ben.token, { emoji: '⛳' });
  assert.deepEqual(r2.data.message.reactions['⛳'], ['agent']);
  ambientScript = () => ({ react: null, offer: null });
});

test('the vault keeps values write-only', async () => {
  const bad = await api('POST', `/api/groups/${T.g.id}/secrets`, T.ben.token, { name: 'Bad Name', value: 'x' });
  assert.equal(bad.status, 400);
  const ok = await api('POST', `/api/groups/${T.g.id}/secrets`, T.ben.token, { name: 'moorepark_member', value: SECRET, description: "Ben's Moore Park member number" });
  assert.equal(ok.status, 200);
  const list = await api('GET', `/api/groups/${T.g.id}/secrets`, T.sam.token);
  assert.deepEqual(list.data.secrets.map((s) => s.name), ['moorepark_member']);
  assert.ok(!JSON.stringify(list.data).includes(SECRET));
  assert.ok(!JSON.stringify(engine().meta).includes(SECRET), 'stored encrypted');
});

test('research → approval → booking, recorded in a new Golf space', async () => {
  const start = `http://${demoHost}/moorepark`;
  agentScript = (body) => {
    const done = body.messages.filter((m) => m.role === 'tool').map((m) => JSON.parse(m.content));
    const n = done.length;
    if (n === 0) return call('use_computer', { goal: 'Find a Saturday tee time around 7am for 3 at Moore Park', start_url: start, mode: 'research' });
    if (n === 1) {
      // act mode without approval must be refused
      return call('use_computer', { goal: 'Book it', start_url: start, mode: 'act', approval_id: 'ap_fake' });
    }
    if (n === 2) {
      assert.match(done[1].error, /approved approval_id/);
      return call('request_approval', { title: 'Book Moore Park, Sat 7:12am for 3', details: ['3 players · $74 each · $222 total', "Booked under Ben's member number"], site: demoHost, plan: 'Book the Saturday 07:12 tee time for 3 players under Ben with the vault member number' });
    }
    return { content: 'Found 7:12 on Saturday. Someone tap Approve and I will book it.' };
  };
  await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages`, T.mick.token, { text: '@Shout book us golf Saturday around 7 at Moore Park, 3 of us' });
  await engine().agent.idle();
  let list = await msgs(lounge());
  const research = list.find((m) => m.card?.type === 'computer');
  assert.equal(research.card.status, 'done', JSON.stringify(research.card));
  assert.ok(research.card.image?.includes('/media/'), 'live screenshot on the computer card');
  assert.ok(research.card.lines.some((l) => /vault/.test(l)), research.card.lines.join(' | '));
  const approval = list.find((m) => m.card?.type === 'approval');
  assert.equal(approval.card.status, 'pending');
  assert.equal(approval.card.site, demoHost);
  assert.deepEqual(approval.buttons.map((b) => b.id), ['approve', 'decline']);
  assert.equal(list.at(-1).text, 'Found 7:12 on Saturday. Someone tap Approve and I will book it.');
  let bookings = await (await fetch(`http://${demoHost}/moorepark/bookings.json`)).json();
  assert.equal(bookings.length, 0, 'research mode could not book');

  // Sam approves → the agent books it and records it in a new Golf space
  agentScript = (body) => {
    const text = lastUserText(body);
    const done = body.messages.filter((m) => m.role === 'tool').map((m) => JSON.parse(m.content));
    const apId = (text.match(/APPROVED request (ap_[a-z0-9]+)/) || [])[1];
    if (done.length === 0) { globalThis.__stopEarly = true; return call('use_computer', { goal: 'Book Saturday 07:12 for 3 under Ben', start_url: start, mode: 'act', approval_id: apId }); }
    if (done.length === 1) {
      // the browser stopped before submitting: the approval must still be usable
      assert.equal(done[0].submitted, false);
      assert.match(done[0].note, /still valid/);
      return call('use_computer', { goal: 'Book Saturday 07:12 for 3 under Ben', start_url: start, mode: 'act', approval_id: (done[0].note.match(/approval (ap_[a-z0-9]+)/) || [])[1] });
    }
    if (done.length === 2) { assert.match(done[1].result, /Booked: MP-\d+/); assert.equal(done[1].submitted, true); return call('create_space', { template: 'golf' }); }
    if (done.length === 3) {
      const sat = new Date(); sat.setDate(sat.getDate() + ((6 - sat.getDay() + 7) % 7 || 7)); sat.setHours(7, 12, 0, 0);
      return call('run_new_space_action', { space_id: done[2].space_id, action: 'plan_round', params: { when: sat.getTime() + 86400000 * 7, course: 'Moore Park', note: `Booked by Shout · ${done[1].result.replace('Booked: ', 'ref ')}` } });
    }
    return { content: 'Booked ✓ Saturday 7:12 at Moore Park.' };
  };
  const press = await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages/${approval.id}/press`, T.sam.token, { buttonId: 'approve' });
  assert.equal(press.status, 200);
  assert.equal(press.data.message.card.status, 'approved');
  assert.equal(press.data.message.card.by, T.sam.user.id);
  await engine().agent.idle();
  bookings = await (await fetch(`http://${demoHost}/moorepark/bookings.json`)).json();
  assert.equal(bookings.length, 1);
  assert.equal(bookings[0].players, 3);
  list = await msgs(lounge());
  assert.equal(list.at(-1).text, 'Booked ✓ Saturday 7:12 at Moore Park.');
  const snap = (await api('GET', `/api/groups/${T.g.id}`, T.ben.token)).data;
  const golf = snap.spaces.find((s) => s.app?.id === 'golf');
  assert.ok(golf, 'the agent made a Golf space');
  assert.match(snap.states[golf.id].summary, /Moore Park · 1 in/);
  assert.match(snap.states[golf.id].state.next.note, /ref MP-\d+/);
  // the approval can't be reused, and pressing again is refused
  const again = await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages/${approval.id}/press`, T.ben.token, { buttonId: 'approve' });
  assert.equal(again.status, 400);
  // the secret value never left the server
  assert.ok(!bodies.some((b) => b.includes(SECRET)), 'never sent to the model');
  assert.ok(!JSON.stringify(list).includes(SECRET), 'never in chat');
  const activity = (await api('GET', `/api/groups/${T.g.id}/agent/activity`, T.ben.token)).data.activity;
  assert.ok(activity.some((r) => r.steps.some((s) => s.tool === 'vault')), 'vault use is logged');
  T.golf = golf.id;
});

test('scheduled tasks run on time and post in the chat', async () => {
  agentScript = (body) => {
    const done = body.messages.filter((m) => m.role === 'tool');
    if (/Now: Scheduled task/.test(lastUserText(body))) return { content: 'Thursday check: 6:52, 7:12 and 7:44 are free Saturday.' };
    if (/every Thursday/.test(lastUserText(body)) && !done.length) return call('schedule_task', { instruction: 'Check next Saturday tee times at Moore Park and post the best three', every: 'week', weekday: 4, hour: 18, minute: 0 });
    return { content: "Sorted, I'll check every Thursday at 6pm." };
  };
  await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages`, T.ben.token, { text: '@Shout every Thursday at 6pm check Saturday tee times and post the best three' });
  await engine().agent.idle();
  const tasks = (await api('GET', `/api/groups/${T.g.id}/agent/tasks`, T.ben.token)).data.tasks;
  assert.equal(tasks.length, 1);
  const local = new Date(tasks[0].next).toLocaleString('en-AU', { timeZone: 'Australia/Sydney', weekday: 'long', hour: 'numeric', hour12: true });
  assert.match(local, /Thursday.*6/);
  const e = engine();
  e.meta.jobs.find((j) => j.action === '__agent_task').at = Date.now() - 1;
  e.runDue();
  await e.agent.idle();
  assert.equal((await msgs(lounge())).at(-1).text, 'Thursday check: 6:52, 7:12 and 7:44 are free Saturday.');
  const after = (await api('GET', `/api/groups/${T.g.id}/agent/tasks`, T.ben.token)).data.tasks;
  assert.ok(after[0].next > Date.now() + 86400000, 'rescheduled for next week');
  const del = await api('DELETE', `/api/groups/${T.g.id}/agent/tasks/${after[0].id}`, T.ben.token);
  assert.equal(del.status, 200, JSON.stringify(del.data));
  assert.equal((await api('GET', `/api/groups/${T.g.id}/agent/tasks`, T.ben.token)).data.tasks.length, 0);
});

test('apps are just apps: source, remix a template, copy a space', async () => {
  const src = await api('GET', `/api/groups/${T.g.id}/spaces/${T.golf}/source`, T.sam.token);
  assert.match(src.data.logic, /define\(/);
  assert.match(src.data.html, /shout\.subscribe/);
  const remix = await api('POST', `/api/groups/${T.g.id}/drafts`, T.sam.token, { prompt: 'Golf, but for tennis', templateId: 'golf' });
  assert.equal(remix.status, 200, JSON.stringify(remix.data));
  const pub = await api('POST', `/api/groups/${T.g.id}/drafts/${remix.data.draft.id}/publish`, T.sam.token, {});
  assert.equal(pub.data.space.name, 'Tennis');
  assert.notEqual(pub.data.space.id, T.golf);
  const lib = await api('GET', `/api/groups/${T.g.id}/apps`, T.sam.token);
  assert.ok(lib.data.group.some((a) => a.name === 'Tennis'));
  const copy = await api('POST', `/api/groups/${T.g.id}/spaces`, T.mick.token, { copyFrom: pub.data.space.id, name: 'Squash' });
  assert.equal(copy.data.space.app.name, 'Tennis');
});

test('rename the agent; it answers to its new name', async () => {
  const r = await api('PATCH', `/api/groups/${T.g.id}/agent`, T.ben.token, { name: 'Caddie', emoji: '🏌️', mode: 'quiet' });
  assert.equal(r.data.agent.name, 'Caddie');
  agentScript = () => ({ content: 'Caddie here.' });
  await api('POST', `/api/groups/${T.g.id}/spaces/${lounge()}/messages`, T.sam.token, { text: 'hey caddie, you good?' });
  await engine().agent.idle();
  assert.equal((await msgs(lounge())).at(-1).text, 'Caddie here.');
});

test('nextRun handles hourly, daily, weekly and once in the group time zone', () => {
  const base = Date.UTC(2026, 11, 2, 0, 0); // Wed 11:00 in Sydney (UTC+11)
  const fmt = (t) => new Date(t).toLocaleString('en-AU', { timeZone: 'Australia/Sydney', weekday: 'short', hour: 'numeric', minute: '2-digit', hour12: false });
  assert.match(fmt(nextRun({ every: 'day', hour: 18, minute: 0 }, 'Australia/Sydney', base)), /Wed.*18:00/);
  assert.match(fmt(nextRun({ every: 'week', weekday: 4, hour: 18, minute: 0 }, 'Australia/Sydney', base)), /Thu.*18:00/);
  assert.match(fmt(nextRun({ every: 'hour', minute: 30 }, 'Australia/Sydney', base)), /11:30/);
  assert.equal(nextRun({ every: 'once', at: base - 1 }, 'Australia/Sydney', base), null);
});
