// The AI: private whispers that can run a space's actions for the asker, and
// the app builder that writes a mini-app (logic + html) and has bots playtest it.
import { truncateJson } from './util.js';
import { checkSchema, sampleParams, validateParams } from './schema.js';
import { AppError } from './sandbox.js';

export function createAI({ llm, sandbox, log = console }) {
  if (!llm?.available()) return null;
  return {
    ask: (engine, user, sid, text) => ask({ llm, engine, user, sid, text, log }),
    buildApp: (opts) => buildApp({ llm, sandbox, log, ...opts }),
  };
}

// ---------- whispers ----------

async function ask({ llm, engine, user, sid, text, log }) {
  const space = engine.space(sid);
  const lounge = space.kind === 'lounge';
  // In the lounge the AI can reach every space's tools; in a space, only that one.
  const targets = lounge ? engine.meta.spaces.filter((s) => !s.archived && engine.apps.has(s.id)) : (engine.apps.has(sid) ? [space] : []);
  const tools = [];
  const map = new Map();
  for (const s of targets) {
    for (const t of engine.apps.get(s.id).tools) {
      if (t.system) continue;
      const name = `${tools.length}_${t.name}`.replace(/[^a-zA-Z0-9_-]/g, '_').slice(0, 64);
      map.set(name, { space: s.id, action: t.name });
      tools.push({ name, description: `[${s.emoji} ${s.name}] ${t.title}: ${t.description}`.slice(0, 1000), parameters: t.params });
    }
  }
  const states = targets.map((s) => `${s.emoji} ${s.name} state: ${truncateJson(engine.stateOf(s.id).state, lounge ? 2500 : 6000)}`).join('\n');
  const recent = engine.history(sid, null, 25).messages
    .map((m) => `${m.userId ? engine.member(m.userId)?.name || 'Someone' : m.kind === 'ai' ? 'Shout' : '•'}: ${m.text || (m.media ? `[${m.media.type}]` : '')}`)
    .join('\n');
  const members = engine.meta.members.map((m) => `${m.name} (${m.id})`).join(', ');
  const local = new Date().toLocaleString('en-AU', { timeZone: engine.meta.group.tz, weekday: 'long', day: 'numeric', month: 'long', hour: 'numeric', minute: '2-digit' });
  const system = [
    `You are Shout, a quiet helper living inside a friend group called "${engine.meta.group.name}". You are in "${space.emoji} ${space.name}".`,
    `You are replying privately to ${user.name} (member id ${user.id}); nobody else sees this unless they share it.`,
    `Members: ${members}. Group time zone: ${engine.meta.group.tz}. Local time now: ${local} (epoch ms ${Date.now()}).`,
    tools.length ? 'Use the tools to do things when the asker clearly asks you to. Use member ids for member params (default to the asker). Date-time params are epoch milliseconds in the group time zone.' : 'There are no app tools here, just chat.',
    'Then reply in plain text: short (under 60 words), warm, a bit cheeky, Australian English. Never invent facts that are not in the state or messages.',
  ].join('\n');
  const messages = [{ role: 'user', content: [states ? `Current state:\n${states}` : '', recent ? `Recent messages:\n${recent}` : '', `${user.name} asks: ${text}`].filter(Boolean).join('\n\n') }];
  const results = [];
  try {
    for (let round = 0; round < 3; round++) {
      const r = await llm.chatTools({ system, messages, tools, maxTokens: 1000 });
      if (!r.toolCalls.length) return { text: (r.content || 'Done.').trim().slice(0, 800), actions: results };
      messages.push(r.message);
      for (const call of r.toolCalls) {
        const target = map.get(call.name);
        let out;
        if (!target) out = { ok: false, error: `Unknown tool ${call.name}` };
        else {
          try {
            const st = engine.act(user, target.space, target.action, call.args || {}, { via: 'ai' });
            out = { ok: true, summary: st.summary };
            results.push({ name: target.action, params: call.args || {}, ok: true, space: target.space });
          } catch (e) {
            out = { ok: false, error: e.message };
            results.push({ name: target.action, params: call.args || {}, ok: false, error: e.message, space: target.space });
          }
        }
        messages.push({ role: 'tool', tool_call_id: call.id, content: JSON.stringify(out) });
      }
    }
    return { text: results.some((x) => x.ok) ? 'Done.' : 'That did not work — see below.', actions: results };
  } catch (e) {
    log.warn?.(`ask failed: ${e.message}`);
    return { text: results.length ? 'Done, but I lost my train of thought.' : 'Sorry — my brain timed out. Try again in a sec.', actions: results };
  }
}

// ---------- the app builder ----------

const BUILD_SYSTEM = String.raw`You build tiny live apps ("mini-apps") for friend groups on Shout. Each app is pinned to a group chat space. You write two files:

1. LOGIC — plain JavaScript (ES2020, no imports, no modules, no async, no Date.now()) that calls define({...}) once. It runs on the server in a sandbox; it is the single source of truth for state and actions.
2. HTML — one self-contained HTML document: the pinned page people see. It talks to state only through window.shout.

LOGIC FORMAT
define({
  name, emoji, description,
  initialState(ctx) { return {...plain JSON...}; },
  actions: {
    action_name: {
      title: "Short label", description: "What it does (shown to people and to AI agents)",
      icon: null, chip: true /* true for the 2-3 most common actions */, system: false /* true = only run by ctx.schedule */,
      params: { type: "object", properties: { ... }, required: [...] },
      run(state, params, ctx) { /* mutate state (or return a new one); call ctx.fail("message") to reject */ }
    }
  },
  summary(state, ctx) { return "one line, <= 50 chars, e.g. 'Sam's turn · due Sun 6pm'"; },
  attention(state, ctx) { return [{ userId, text, due /* ms or null */, actions: [{ name, params, label }] }]; }, // things a specific person should do
  migrate(state, ctx) { return state; } // optional: upgrade old state when the app is changed
});

ctx: actor {id,name} ({id:"system"} for scheduled runs), members [{id,name}], now (ms), tz, tzOffsetMinutes, random(), id(prefix), memberName(id), fail(msg),
notify(userIds|"all", text) (private push), post(text) (one-line row in this space's chat, use sparingly), announce(text) (row in the group's main chat, rare: results/milestones),
schedule(atMs, actionName, params, key) (run a system action later; same key replaces), cancel(key), local(ms) -> {year,month,day,weekday,hour,minute} in group tz,
at({weekday?, hour, minute}, afterMs?) -> next matching local time in ms.

PARAMS (JSON Schema subset — native apps render forms from it): root {type:"object", properties, required}. Property types: string, number, integer, boolean, array (items: string/number/integer).
Keywords: title, description, enum (+ enumTitles), default, minimum, maximum, maxLength, minItems, maxItems.
format: "member" (a member id; defaults to the actor when optional), "media-url" (an uploaded photo/video URL), "date-time" (epoch ms number), "multiline".
Deterministic: use ctx.now and ctx.random(), never Date.now() or Math.random(). Keep state small (< 100 KB). Validate inputs with ctx.fail.
ctx.members can change (people join later): never assume the member list from initialState is final — merge new members in when actions run, and handle ids that are no longer members.

HTML RULES
- One complete HTML document with inline <style> and <script>. NO external scripts, fonts, images or network calls (blocked by CSP). Use emoji and CSS for visuals.
- Theme CSS variables are injected: --bg --surface --surface-2 --text --muted --border --accent --accent-text --good --bad --radius --font --inset. Use them for every colour so light and dark mode both work. body padding-bottom must include var(--inset).
- Mobile-first (phone width 360-430px), big tap targets (>= 44px), friendly empty states.
- The SDK: await shout.ready; shout.state; shout.me {id,name,color}; shout.members [{id,name,color}]; shout.member(id); shout.tools;
  shout.subscribe((state, info) => render()) — call render from here; shout.act(name, params) -> Promise (rejects with Error(message), show it);
  shout.upload(file, onProgress) -> Promise<{url,type}> for photos/videos (use <input type=file accept="image/*" or "video/*">);
  shout.confirm(message) -> Promise<boolean> (use instead of window.confirm); shout.haptic("success"|"error"|"light"); shout.fmt.time/date/day/relative(ms).
- Never use innerHTML with user text; build elements with document.createElement / textContent.
- Do not keep state in the page except UI state (selected tab etc.); everything shared goes through shout.act.

Keep it compact: logic under ~250 lines, HTML under ~350 lines. Polished but lean.

OUTPUT FORMAT — exactly these three blocks, nothing else:
<app>
name: <short name>
emoji: <one emoji>
description: <one sentence>
</app>
<logic>
...javascript...
</logic>
<html>
...html document...
</html>`;

const EXAMPLE = String.raw`EXAMPLE (a small "who's driving" app):
<app>
name: Who's driving
emoji: 🚗
description: Rotates the driver fairly and keeps score of who owes a lift.
</app>
<logic>
define({
  name: "Who's driving", emoji: '🚗', description: 'Rotates the driver fairly.',
  initialState: function (ctx) { return { tally: {}, next: null, trips: [] }; },
  actions: {
    drove: { title: 'I drove', chip: true, description: 'Log that you drove this time.',
      params: { type: 'object', properties: { note: { type: 'string', maxLength: 80, title: 'Where to?' } } },
      run: function (state, p, ctx) {
        state.tally[ctx.actor.id] = (state.tally[ctx.actor.id] || 0) + 1;
        state.trips.unshift({ id: ctx.id('t'), by: ctx.actor.id, note: p.note || '', at: ctx.now });
        if (state.trips.length > 50) state.trips.length = 50;
        var low = null;
        for (var i = 0; i < ctx.members.length; i++) { var id = ctx.members[i].id; if (low === null || (state.tally[id] || 0) < (state.tally[low] || 0)) low = id; }
        state.next = low;
      } }
  },
  summary: function (state, ctx) { return state.next ? ctx.memberName(state.next) + ' drives next' : 'Nobody has driven yet'; },
  attention: function (state, ctx) { return state.next ? [{ userId: state.next, text: "You're driving next time", due: null, actions: [] }] : []; }
});
</logic>
<html>
<!doctype html><html><head><style>
body{margin:0;padding:16px 16px calc(var(--inset) + 24px);font:16px/1.4 var(--font);background:var(--bg);color:var(--text)}
.card{background:var(--surface);border:1px solid var(--border);border-radius:var(--radius);padding:16px;margin-bottom:12px}
.big{font-size:26px;font-weight:800}.muted{color:var(--muted)}
button{width:100%;padding:14px;border:0;border-radius:14px;background:var(--accent);color:var(--accent-text);font:inherit;font-weight:700}
</style></head><body><div id="app"></div><script>
function el(t, cls, text) { var e = document.createElement(t); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
function render(s) {
  var app = document.getElementById('app'); app.replaceChildren();
  var top = el('div', 'card');
  top.append(el('div', 'muted', 'Next driver'), el('div', 'big', s.next ? shout.member(s.next).name : 'Anyone!'));
  var b = el('button', null, 'I drove 🚗');
  b.onclick = function () { shout.act('drove', {}).then(function () { shout.haptic('success'); }).catch(function (e) { alert(e.message); }); };
  app.append(top, b);
}
shout.subscribe(render);
</script></body></html>
</html>`;

function parseBlocks(text) {
  const get = (tag) => {
    const m = text.match(new RegExp(`<${tag}>\\s*([\\s\\S]*?)\\s*</${tag}>`, 'i'));
    return m ? m[1] : '';
  };
  const head = get('app');
  const field = (k) => (head.match(new RegExp(`^\\s*${k}\\s*:\\s*(.+)$`, 'mi')) || [])[1]?.trim() || '';
  let logic = get('logic').replace(/^```[a-z]*\n?|```$/g, '');
  let html = get('html').replace(/^```[a-z]*\n?|```$/g, '');
  return { name: field('name').slice(0, 40), emoji: field('emoji').slice(0, 8), description: field('description').slice(0, 200), logic, html };
}

// Bots play the app: random members take random actions with generated params.
export function playtest(sandbox, logic, members, { moves = 48 } = {}) {
  const errors = [];
  const add = (e) => { if (!errors.includes(e) && errors.length < 8) errors.push(e); };
  let meta;
  try { meta = sandbox.meta(logic); } catch (e) { return { ok: false, moves: 0, successes: 0, errors: [e.message] }; }
  const actions = meta.actions.filter((a) => a.hasRun);
  if (!actions.length) add('The app has no actions with a run() function');
  for (const a of actions) for (const p of checkSchema(a.params, `${a.name}.params`)) add(p);
  if (!meta.hasSummary) add('summary(state, ctx) is missing');
  const ids = members.map((m) => m.id);
  let seed = 12345;
  const rand = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
  let now = Date.now();
  const ctx = (actor) => ({ actor, members, now, tz: 'Australia/Sydney', tzOffsetMinutes: 660, seed: Math.floor(rand() * 1e9) });
  let state;
  let jobs = [];
  const track = (fx) => {
    for (const f of fx || []) {
      if (f.type === 'schedule') { if (f.key) jobs = jobs.filter((j) => j.key !== f.key); jobs.push(f); }
      if (f.type === 'cancel') jobs = jobs.filter((j) => j.key !== f.key);
    }
  };
  try {
    const r = sandbox.init(logic, ctx(members[0]));
    state = r.state;
    track(r.effects);
    for (const v of r.viewErrors || []) add(v);
  } catch (e) {
    return { ok: false, moves: 0, successes: 0, errors: [`initialState: ${e.message}`, ...errors] };
  }
  let done = 0;
  let successes = 0;
  const players = actions.filter((a) => !a.system);
  for (let i = 0; i < moves && players.length && errors.length < 8; i++) {
    now += Math.floor(rand() * 6 * 3600000);
    // fire due scheduled actions like the real scheduler
    const due = jobs.filter((j) => j.at <= now);
    jobs = jobs.filter((j) => j.at > now);
    for (const j of due) {
      try { const r = sandbox.act(logic, state, j.action, j.params || {}, ctx(null)); state = r.state; track(r.effects); }
      catch (e) { if (!e.userError) add(`scheduled ${j.action}: ${e.message}`); }
    }
    const a = players[Math.floor(rand() * players.length)];
    const actor = members[Math.floor(rand() * members.length)];
    const raw = sampleParams(a.params, { memberIds: ids, now, rand });
    const v = validateParams(a.params, raw, { actorId: actor.id, memberIds: ids });
    if (v.error) continue;
    done++;
    try {
      const r = sandbox.act(logic, state, a.name, v.params, ctx(actor));
      state = r.state;
      track(r.effects);
      successes++;
      for (const ve of r.viewErrors || []) add(ve);
      if (!Array.isArray(r.attention)) add('attention() must return an array');
    } catch (e) {
      if (e instanceof AppError && e.userError) continue;
      add(`${a.name}(${JSON.stringify(v.params)}): ${e.message}`);
    }
  }
  if (players.length && successes === 0) add('Bots could not complete a single action — rules may be too strict or broken');
  return { ok: errors.length === 0, moves: done, successes, errors };
}

function checkHtml(html) {
  const out = [];
  if (!/<html|<body|<div/i.test(html)) out.push('HTML is missing');
  if (!/shout\.(subscribe|act|ready|state)/.test(html)) out.push('HTML never uses the shout SDK (shout.subscribe / shout.act)');
  if (/<script[^>]+src=["']?https?:/i.test(html)) out.push('HTML loads an external script (blocked)');
  if (html.length > 300000) out.push('HTML is too big');
  return out;
}

async function buildApp({ llm, sandbox, log, prompt, base, members, groupName, tz }) {
  const people = members.length >= 2 ? members : [...members, { id: 'u_bot1', name: 'Alex' }, { id: 'u_bot2', name: 'Jordan' }];
  const intro = base
    ? `Change this existing app as requested. Keep existing state working (add a migrate() if the state shape changes). Return the complete new files.\n\nCURRENT APP\n<app>\nname: ${base.name}\nemoji: ${base.emoji}\ndescription: ${base.description}\n</app>\n<logic>\n${base.logic}\n</logic>\n<html>\n${base.html}\n</html>\n\nCHANGE REQUEST: ${prompt}`
    : `Build this app for the group "${groupName}" (members: ${members.map((m) => m.name).join(', ')}; time zone ${tz}).\n\nREQUEST: ${prompt}`;
  const messages = [{ role: 'user', content: `${EXAMPLE}\n\n${intro}` }];
  let last = null;
  for (let attempt = 0; attempt < 2; attempt++) {
    const text = await llm.chat({ system: BUILD_SYSTEM, messages, smart: true, maxTokens: 32000, timeoutMs: llm.cfg.buildTimeoutMs });
    const app = parseBlocks(text);
    const problems = [];
    if (!app.logic) problems.push('Missing <logic> block');
    if (!app.html) problems.push('Missing <html> block');
    const pt = app.logic ? playtest(sandbox, app.logic, people) : { ok: false, moves: 0, successes: 0, errors: [] };
    problems.push(...pt.errors, ...(app.html ? checkHtml(app.html) : []));
    last = { ...app, name: app.name || base?.name || 'New app', emoji: app.emoji || base?.emoji || '✨', description: app.description || prompt.slice(0, 120),
      playtest: { ok: problems.length === 0, moves: pt.moves, successes: pt.successes, errors: problems } };
    if (!problems.length) return last;
    log.info?.(`build attempt ${attempt + 1} had problems: ${problems.join(' | ')}`);
    messages.push({ role: 'assistant', content: text });
    messages.push({ role: 'user', content: `Bots playtested your app and found these problems:\n- ${problems.join('\n- ')}\n\nFix them and return all three blocks again.` });
  }
  return last;
}
