// Runs mini-app logic (docs/APPS.md) inside QuickJS compiled to WebAssembly.
// Each call gets a fresh runtime with a memory cap and a deadline, so a buggy
// or hostile app can't hang the room, read other rooms or touch the network.
//
// The QuickJS module is injected: Node loads the wasm file itself, the Worker
// passes the precompiled WebAssembly.Module (see worker/index.js).

export class AppError extends Error {
  constructor(message, { userError = false, stack = '' } = {}) {
    super(message);
    this.userError = userError;
    this.appStack = stack;
  }
}

const PRELUDE = String.raw`
var __app = null;
function define(a) { __app = a; }
var console = { log: function () {}, info: function () {}, warn: function () {}, error: function () {} };
function __ctx(c, fx) {
  var seed = (c.seed >>> 0) || 1;
  function rand() { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return seed / 4294967296; }
  var n = 0;
  var members = c.members || [];
  var off = c.tzOffsetMinutes || 0;
  function local(ms) {
    var d = new Date(Number(ms) + off * 60000);
    return { year: d.getUTCFullYear(), month: d.getUTCMonth() + 1, day: d.getUTCDate(), weekday: d.getUTCDay(), hour: d.getUTCHours(), minute: d.getUTCMinutes() };
  }
  return {
    actor: c.actor || { id: 'system', name: 'Shout' },
    members: members,
    now: c.now,
    tz: c.tz,
    tzOffsetMinutes: off,
    random: rand,
    id: function (p) { n++; return (p || 'id') + '_' + c.now.toString(36) + n.toString(36) + Math.floor(rand() * 46656).toString(36); },
    memberName: function (id) { for (var i = 0; i < members.length; i++) if (members[i].id === id) return members[i].name; return 'Someone'; },
    fail: function (msg) { var e = new Error(String(msg)); e.__userError = true; throw e; },
    notify: function (ids, text) { fx.push({ type: 'notify', ids: ids, text: String(text) }); },
    post: function (text) { fx.push({ type: 'post', text: String(text) }); },
    announce: function (text) { fx.push({ type: 'announce', text: String(text) }); },
    schedule: function (at, action, params, key) { fx.push({ type: 'schedule', at: Number(at), action: String(action), params: params || {}, key: key == null ? null : String(key) }); },
    cancel: function (key) { fx.push({ type: 'cancel', key: String(key) }); },
    local: local,
    at: function (spec, after) {
      spec = spec || {};
      var base = after == null ? c.now : Number(after);
      var l = new Date(base + off * 60000);
      var cand = Date.UTC(l.getUTCFullYear(), l.getUTCMonth(), l.getUTCDate(), spec.hour || 0, spec.minute || 0);
      if (spec.weekday != null) {
        var diff = (Number(spec.weekday) - new Date(cand).getUTCDay() + 7) % 7;
        cand += diff * 86400000;
        if (cand <= base + off * 60000) cand += 7 * 86400000;
      } else if (cand <= base + off * 60000) cand += 86400000;
      return cand - off * 60000;
    }
  };
}
function __views(state, ctx) {
  var out = { summary: '', attention: [], viewErrors: [] };
  try { if (typeof __app.summary === 'function') out.summary = String(__app.summary(state, ctx) || ''); }
  catch (e) { out.viewErrors.push('summary: ' + (e && e.message || e)); }
  try {
    if (typeof __app.attention === 'function') {
      var a = __app.attention(state, ctx) || [];
      if (!Array.isArray(a)) throw new Error('attention() must return an array');
      out.attention = a;
    }
  } catch (e) { out.viewErrors.push('attention: ' + (e && e.message || e)); }
  return out;
}
function __drive(inStr) {
  var input = JSON.parse(inStr);
  var fx = [];
  try {
    if (!__app || typeof __app !== 'object') throw new Error('The app logic must call define({...})');
    var ctx = __ctx(input.ctx || {}, fx);
    var acts = __app.actions || {};
    if (input.op === 'meta') {
      var list = [];
      for (var k in acts) {
        var a = acts[k] || {};
        list.push({ name: k, title: a.title || k, description: a.description || '', params: a.params || { type: 'object', properties: {} },
          icon: a.icon || null, chip: !!a.chip, system: !!a.system, hasRun: typeof a.run === 'function' });
      }
      return JSON.stringify({ name: __app.name || '', emoji: __app.emoji || '', description: __app.description || '', actions: list,
        hasInit: typeof __app.initialState === 'function' || (__app.initialState && typeof __app.initialState === 'object'),
        hasSummary: typeof __app.summary === 'function', hasAttention: typeof __app.attention === 'function', hasMigrate: typeof __app.migrate === 'function' });
    }
    if (input.op === 'init') {
      var s = typeof __app.initialState === 'function' ? __app.initialState(ctx) : (__app.initialState || {});
      if (s === undefined || s === null) s = {};
      var v0 = __views(s, ctx);
      return JSON.stringify({ state: s, effects: fx, summary: v0.summary, attention: v0.attention, viewErrors: v0.viewErrors });
    }
    if (input.op === 'act') {
      var act = acts[input.action];
      if (!act || typeof act.run !== 'function') throw new Error('Unknown action ' + input.action);
      var state = input.state;
      var r = act.run(state, input.params || {}, ctx);
      if (r !== undefined) state = r;
      var v = __views(state, ctx);
      return JSON.stringify({ state: state, effects: fx, summary: v.summary, attention: v.attention, viewErrors: v.viewErrors });
    }
    if (input.op === 'views') {
      return JSON.stringify(__views(input.state, ctx));
    }
    if (input.op === 'migrate') {
      var m = typeof __app.migrate === 'function' ? __app.migrate(input.state, ctx) : input.state;
      if (m === undefined) m = input.state;
      var v2 = __views(m, ctx);
      return JSON.stringify({ state: m, effects: fx, summary: v2.summary, attention: v2.attention, viewErrors: v2.viewErrors });
    }
    throw new Error('Unknown op ' + input.op);
  } catch (e) {
    return JSON.stringify({ error: String((e && e.message) || e), userError: !!(e && e.__userError), stack: String((e && e.stack) || '') });
  }
}
`;

export const MAX_STATE_BYTES = 256 * 1024;

export class Sandbox {
  constructor(loadModule, { timeoutMs = 100, memoryBytes = 16 * 1024 * 1024 } = {}) {
    this.loadModule = loadModule;
    this.timeoutMs = timeoutMs;
    this.memoryBytes = memoryBytes;
    this.Q = null;
    this.loading = null;
  }

  ready() {
    this.loading ||= Promise.resolve(this.loadModule()).then((Q) => { this.Q = Q; });
    return this.loading;
  }

  #run(logic, input) {
    if (!this.Q) throw new Error('sandbox not ready');
    const rt = this.Q.newRuntime();
    rt.setMemoryLimit(this.memoryBytes);
    rt.setMaxStackSize(1024 * 1024);
    const deadline = Date.now() + this.timeoutMs;
    rt.setInterruptHandler(() => Date.now() > deadline);
    const vm = rt.newContext();
    try {
      const pre = vm.evalCode(PRELUDE, 'prelude.js');
      if (pre.error) { pre.error.dispose(); throw new Error('prelude failed'); }
      pre.value.dispose();
      const loaded = vm.evalCode(String(logic || ''), 'logic.js');
      if (loaded.error) {
        const e = vm.dump(loaded.error);
        loaded.error.dispose();
        throw new AppError(`App logic failed to load: ${e?.message || e}`, { stack: e?.stack || '' });
      }
      loaded.value.dispose();
      const s = vm.newString(JSON.stringify(input));
      vm.setProp(vm.global, '__in', s);
      s.dispose();
      const res = vm.evalCode('__drive(__in)', 'driver.js');
      if (res.error) {
        const e = vm.dump(res.error);
        res.error.dispose();
        const msg = e?.message === 'interrupted' ? 'The app took too long (over the time limit)' : String(e?.message || e);
        throw new AppError(msg, { stack: e?.stack || '' });
      }
      const text = vm.getString(res.value);
      res.value.dispose();
      const out = JSON.parse(text);
      if (out.error) throw new AppError(out.error, { userError: out.userError, stack: out.stack });
      return out;
    } catch (e) {
      if (e instanceof AppError) throw e;
      const m = String(e?.message || e);
      throw new AppError(/memory/i.test(m) ? 'The app ran out of memory' : m);
    } finally {
      try { vm.dispose(); } catch { /* already gone */ }
      try { rt.dispose(); } catch { /* already gone */ }
    }
  }

  meta(logic) {
    return this.#run(logic, { op: 'meta', ctx: { now: Date.now(), members: [] } });
  }

  init(logic, ctx) {
    return checkState(this.#run(logic, { op: 'init', ctx }));
  }

  act(logic, state, action, params, ctx) {
    return checkState(this.#run(logic, { op: 'act', state, action, params, ctx }));
  }

  views(logic, state, ctx) {
    return this.#run(logic, { op: 'views', state, ctx });
  }

  migrate(logic, state, ctx) {
    return checkState(this.#run(logic, { op: 'migrate', state, ctx }));
  }
}

function checkState(out) {
  const size = JSON.stringify(out.state ?? null).length;
  if (size > MAX_STATE_BYTES) throw new AppError(`State is too big (${Math.round(size / 1024)} KB > 256 KB)`);
  out.summary = String(out.summary || '').slice(0, 80);
  out.attention = Array.isArray(out.attention) ? out.attention : [];
  return out;
}

// Node: load the wasm variant from node_modules.
export async function nodeQuickJS() {
  const { newQuickJSWASMModuleFromVariant } = await import('quickjs-emscripten-core');
  const variant = (await import('@jitl/quickjs-wasmfile-release-sync')).default;
  return newQuickJSWASMModuleFromVariant(variant);
}
