// One group: members, the lounge, spaces, their pinned apps' state, messages,
// live connections, scheduled app actions and drafts. Runtime-agnostic: the
// Node server keeps one per group in memory; the Worker keeps one per Durable
// Object. Everything that matters is persisted through GroupStore.
import { rid, cleanText, tzOffsetMinutes, validTz, HttpError } from './util.js';
import { validateParams, EMPTY_PARAMS } from './schema.js';
import { AppError } from './sandbox.js';
import { BUILTIN_APPS } from './builtin-apps.gen.js';
import { GroupAgent } from './agent.js';

const RECENT = 40;
const PUSH_GAP_MS = 20000;

export function builtinApp(id) {
  return BUILTIN_APPS.find((a) => a.id === id) || null;
}

export class GroupEngine {
  // deps: { gid, store, sandbox, config, notify(userIds, payload), setWake(ms|null), ai, log }
  constructor(deps) {
    Object.assign(this, { gid: deps.gid, store: deps.store, sandbox: deps.sandbox, config: deps.config, ai: deps.ai });
    this.notifyUsers = deps.notify || (async () => {});
    this.setWake = deps.setWake || (() => {});
    this.log = deps.log || console;
    this.meta = null;
    this.apps = new Map(); // spaceId -> { def, tools }
    this.states = new Map(); // spaceId -> { state, version, summary, attention }
    this.recent = new Map(); // spaceId -> [Message]
    this.conns = new Set();
    this.whispers = new Map();
    this.previews = new Map(); // draftId -> { def, tools, st }
    this.lastPush = new Map();
    this.lastOrigin = deps.config?.publicUrl || '';
    // The group's agent (docs/AGENT.md). agentDeps: { llm, computer, saveMedia, allowPrivateHosts }
    this.agent = deps.agentDeps ? new GroupAgent(this, { log: this.log, ...deps.agentDeps }) : null;
  }

  // ---------- lifecycle ----------

  load() {
    this.meta = this.store.loadMeta();
    if (!this.meta) return false;
    for (const [sid, def] of this.store.loadApps()) this.#installApp(sid, def);
    for (const [sid, st] of this.store.loadStates()) this.states.set(sid, st);
    for (const s of this.meta.spaces) this.recent.set(s.id, this.store.messages(s.id, null, RECENT));
    this.#armWake();
    return true;
  }

  get exists() { return !!this.meta; }

  init({ group, owner, starters = [] }) {
    if (this.meta) return this.summaryFor(owner.id);
    this.meta = {
      group: { id: this.gid, name: group.name, emoji: group.emoji || '💬', inviteCode: group.inviteCode, tz: validTz(group.tz) ? group.tz : this.config.defaultTz, createdAt: group.createdAt || Date.now() },
      members: [],
      spaces: [],
      jobs: [],
      reads: {},
      seqs: {},
      muted: {},
    };
    this.#addMember(owner, 'owner');
    const lounge = { id: rid('s'), groupId: this.gid, kind: 'lounge', name: 'Lounge', emoji: '💬', createdBy: owner.id, createdAt: Date.now(), archived: false };
    this.meta.spaces.push(lounge);
    this.recent.set(lounge.id, []);
    this.#save();
    this.#event(lounge.id, `👋 ${owner.name} started ${this.meta.group.name}`);
    for (const id of starters) {
      const app = builtinApp(id);
      if (app) this.createSpace(owner, { appId: id });
    }
    return this.summaryFor(owner.id);
  }

  #save() { this.store.saveMeta(this.meta); }
  saveMeta() { this.#save(); }

  // Jobs for the agent (scheduled tasks) share the app scheduler.
  scheduleJob({ key, spaceId, at, action, params }) {
    this.meta.jobs = this.meta.jobs.filter((j) => j.key !== key);
    this.meta.jobs.push({ id: rid('j'), key, spaceId, at, action, params: params || {} });
    this.#save();
    this.#armWake();
  }

  cancelJob(key) {
    this.meta.jobs = this.meta.jobs.filter((j) => j.key !== key);
    this.#save();
    this.#armWake();
  }

  // ---------- members ----------

  member(id) { return this.meta.members.find((m) => m.id === id) || null; }
  isMember(id) { return !!this.member(id); }

  #addMember(user, role) {
    const existing = this.member(user.id);
    if (existing) {
      Object.assign(existing, { name: user.name, color: user.color, avatarUrl: user.avatarUrl ?? existing.avatarUrl });
      return false;
    }
    this.meta.members.push({ id: user.id, name: user.name, color: user.color, avatarUrl: user.avatarUrl || null, role, joinedAt: Date.now() });
    return true;
  }

  upsertMember(user, role = 'member') {
    const added = this.#addMember(user, role);
    this.#save();
    if (added) this.#membersChanged();
    this.#refreshViews();
    this.broadcast({ t: 'members', members: this.meta.members });
    if (added) this.#event(this.#lounge().id, `👋 ${user.name} joined`);
    return this.summaryFor(user.id);
  }

  removeMember(userId) {
    const m = this.member(userId);
    if (!m) return { ok: true };
    this.meta.members = this.meta.members.filter((x) => x.id !== userId);
    delete this.meta.reads[userId];
    this.#save();
    this.#membersChanged();
    this.#refreshViews();
    this.broadcast({ t: 'members', members: this.meta.members });
    this.#event(this.#lounge().id, `👋 ${m.name} left`);
    return { ok: true };
  }

  // Apps with a migrate() hook get to update their state when people join or leave.
  #membersChanged() {
    for (const [sid, app] of this.apps) {
      if (!app.hasMigrate) continue;
      const prev = this.states.get(sid);
      if (!prev) continue;
      try {
        const r = this.sandbox.migrate(app.def.logic, prev.state, this.ctxFor(null));
        const st = { state: r.state, version: prev.version + 1, summary: r.summary, attention: this.#cleanAttention(sid, r.attention) };
        this.#setState(sid, st);
        this.#applyEffects(sid, r.effects, null);
        this.#broadcastState(sid, st, null, 'members');
      } catch (e) {
        this.log.warn?.(`migrate on member change failed for ${sid}: ${e.message}`);
      }
    }
  }

  // ---------- spaces & apps ----------

  #lounge() { return this.meta.spaces.find((s) => s.kind === 'lounge'); }
  space(id) { return this.meta.spaces.find((s) => s.id === id) || null; }

  #mustSpace(id) {
    const s = this.space(id);
    if (!s || s.archived) throw new HttpError('No such space', 404);
    return s;
  }

  #installApp(spaceId, def) {
    const meta = this.sandbox.meta(def.logic);
    const tools = meta.actions.filter((a) => a.hasRun).map(({ hasRun, ...t }) => ({ ...t, params: t.params || EMPTY_PARAMS }));
    this.apps.set(spaceId, { def, tools, hasMigrate: !!meta.hasMigrate });
    return tools;
  }

  appRef(spaceId) {
    const a = this.apps.get(spaceId);
    if (!a) return null;
    const { id, name, emoji, version, description, source } = a.def;
    return { id, name, emoji, version, description, source, tools: a.tools };
  }

  publicSpace(s) {
    return { id: s.id, groupId: this.gid, kind: s.kind, name: s.name, emoji: s.emoji, app: this.appRef(s.id), createdBy: s.createdBy, createdAt: s.createdAt, archived: !!s.archived };
  }

  ctxFor(actor) {
    const now = Date.now();
    return {
      actor: actor ? { id: actor.id, name: actor.name } : { id: 'system', name: 'Shout' },
      members: this.meta.members.map((m) => ({ id: m.id, name: m.name })),
      now,
      tz: this.meta.group.tz,
      tzOffsetMinutes: tzOffsetMinutes(this.meta.group.tz, now),
      seed: crypto.getRandomValues(new Uint32Array(1))[0],
    };
  }

  createSpace(user, { name, emoji, appId, copyFrom } = {}) {
    let def = null;
    if (copyFrom) {
      const src = this.apps.get(copyFrom)?.def;
      if (!src) throw new HttpError('That space has no app to copy');
      def = { ...src, version: 1 };
    } else if (appId) {
      const b = builtinApp(appId);
      if (b) def = { ...b };
      else if (String(appId).startsWith('d_')) {
        const d = this.store.loadDraft(appId);
        if (!d) throw new HttpError('That draft is gone — build it again', 404);
        def = { id: `gen-${d.id}`, name: d.name, emoji: d.emoji, version: 1, description: d.description, source: 'generated', logic: d.logic, html: d.html };
      } else throw new HttpError('Unknown app');
    }
    const s = {
      id: rid('s'), groupId: this.gid, kind: 'space',
      name: cleanText(name || def?.name || 'New space', 40), emoji: cleanText(emoji || def?.emoji || '💬', 8),
      createdBy: user.id, createdAt: Date.now(), archived: false,
    };
    if (def) {
      try {
        this.#installApp(s.id, def);
        const r = this.sandbox.init(def.logic, this.ctxFor(user));
        this.meta.spaces.push(s);
        this.store.saveApp(s.id, def);
        this.#setState(s.id, { state: r.state, version: 1, summary: r.summary, attention: this.#cleanAttention(s.id, r.attention) });
        this.#applyEffects(s.id, r.effects, user);
      } catch (e) {
        this.apps.delete(s.id);
        throw new HttpError(`Couldn't start that app: ${e.message}`);
      }
    } else this.meta.spaces.push(s);
    this.recent.set(s.id, []);
    this.#save();
    this.broadcast({ t: 'space', space: this.publicSpace(s) });
    const st = this.states.get(s.id);
    if (st) this.#broadcastState(s.id, st, user.id, 'create');
    this.#event(this.#lounge().id, `${s.emoji} ${user.name} made ${s.name}`, s.id);
    return this.publicSpace(s);
  }

  updateSpace(user, sid, { name, emoji, archived } = {}) {
    const s = this.#mustSpace(sid);
    if (name !== undefined) s.name = cleanText(name, 40) || s.name;
    if (emoji !== undefined) s.emoji = cleanText(emoji, 8) || s.emoji;
    if (archived !== undefined && s.kind !== 'lounge') s.archived = !!archived;
    this.#save();
    this.broadcast({ t: 'space', space: this.publicSpace(s) });
    return this.publicSpace(s);
  }

  updateGroup({ name, emoji, tz } = {}) {
    const g = this.meta.group;
    if (name) g.name = cleanText(name, 40);
    if (emoji) g.emoji = cleanText(emoji, 8);
    if (tz) {
      if (!validTz(tz)) throw new HttpError('Unknown time zone');
      g.tz = tz;
    }
    this.#save();
    this.#refreshViews();
    this.broadcast({ t: 'group', group: g });
    return g;
  }

  // Replace a space's app with a new version (from a draft), keeping state.
  #replaceApp(user, sid, def) {
    const old = this.apps.get(sid);
    const version = (old?.def.version || 0) + 1;
    const next = { ...def, id: old?.def.id || def.id, version };
    this.#installApp(sid, next);
    const prev = this.states.get(sid);
    let r;
    try {
      r = prev ? this.sandbox.migrate(next.logic, prev.state, this.ctxFor(user)) : this.sandbox.init(next.logic, this.ctxFor(user));
    } catch (e) {
      if (old) this.#installApp(sid, old.def);
      throw new HttpError(`The new version couldn't take over: ${e.message}`);
    }
    this.store.saveApp(sid, next);
    this.#setState(sid, { state: r.state, version: (prev?.version || 0) + 1, summary: r.summary, attention: this.#cleanAttention(sid, r.attention) });
    this.#applyEffects(sid, r.effects, user);
    const s = this.space(sid);
    this.broadcast({ t: 'space', space: this.publicSpace(s) });
    this.#broadcastState(sid, this.states.get(sid), user.id, 'upgrade');
    this.#event(sid, `✦ ${user.name} updated ${s.name} to v${version}`);
    return this.publicSpace(s);
  }

  // ---------- state ----------

  #setState(sid, st) {
    this.states.set(sid, st);
    this.store.saveState(sid, st);
  }

  #cleanAttention(sid, list) {
    return (list || []).filter((a) => a && typeof a.userId === 'string' && a.text).slice(0, 50).map((a) => ({
      groupId: this.gid, spaceId: sid, userId: a.userId, text: String(a.text).slice(0, 160),
      due: typeof a.due === 'number' ? a.due : null,
      actions: Array.isArray(a.actions) ? a.actions.filter((x) => x && x.name).slice(0, 3).map((x) => ({ name: String(x.name), params: x.params || {}, label: String(x.label || x.name).slice(0, 24) })) : [],
    }));
  }

  // Re-run summary/attention for every app (after members or time zone change).
  #refreshViews() {
    for (const [sid, app] of this.apps) {
      const st = this.states.get(sid);
      if (!st) continue;
      try {
        const v = this.sandbox.views(app.def.logic, st.state, this.ctxFor(null));
        st.summary = String(v.summary || '').slice(0, 80);
        st.attention = this.#cleanAttention(sid, v.attention);
        this.store.saveState(sid, st);
        this.#broadcastState(sid, st, null, 'refresh');
      } catch (e) {
        this.log.warn?.(`views failed for ${sid}: ${e.message}`);
      }
    }
  }

  stateOf(sid) {
    const st = this.states.get(sid);
    return st ? { state: st.state, version: st.version, summary: st.summary, attention: st.attention } : { state: null, version: 0, summary: '', attention: [] };
  }

  // Run an action. actor: a member (or null for the scheduler, with system: true).
  act(actor, sid, action, params, { system = false, via = null } = {}) {
    if (String(sid).startsWith('d_')) return this.#actPreview(actor, sid, action, params);
    this.#mustSpace(sid);
    const app = this.apps.get(sid);
    if (!app) throw new HttpError('This space has no app');
    const tool = app.tools.find((t) => t.name === action);
    if (!tool) throw new HttpError(`Unknown action "${action}"`);
    if (tool.system && !system) throw new HttpError(`"${tool.title}" is run by Shout automatically`);
    const v = validateParams(tool.params, params, { actorId: actor?.id, memberIds: this.meta.members.map((m) => m.id) });
    if (v.error) throw new HttpError(v.error);
    const prev = this.states.get(sid);
    let r;
    try {
      r = this.sandbox.act(app.def.logic, prev.state, action, v.params, this.ctxFor(actor));
    } catch (e) {
      if (e instanceof AppError && e.userError) throw new HttpError(e.message, 409);
      this.log.warn?.(`app crash in ${sid}/${action}: ${e.message}`);
      throw new HttpError(`The app hit a snag: ${e.message}`, 500);
    }
    const st = { state: r.state, version: prev.version + 1, summary: r.summary, attention: this.#cleanAttention(sid, r.attention) };
    this.#setState(sid, st);
    this.#applyEffects(sid, r.effects, actor);
    this.#broadcastState(sid, st, actor?.id || null, action, via);
    return this.stateOf(sid);
  }

  #applyEffects(sid, effects, actor) {
    const space = this.space(sid);
    let jobsChanged = false;
    for (const fx of effects || []) {
      if (fx.type === 'notify') {
        const all = this.meta.members.map((m) => m.id);
        let ids = fx.ids === 'all' ? all.filter((id) => id !== actor?.id) : (Array.isArray(fx.ids) ? fx.ids : [fx.ids]);
        ids = ids.filter((id) => all.includes(id) && !this.meta.muted?.[id]?.[sid]);
        if (ids.length) {
          this.notifyUsers(ids, { title: `${space.emoji} ${space.name} · ${this.meta.group.name}`, body: fx.text.slice(0, 180), gid: this.gid, sid })
            .catch((e) => this.log.warn?.(`notify failed: ${e.message}`));
        }
      } else if (fx.type === 'post') {
        this.#event(sid, fx.text.slice(0, 200));
      } else if (fx.type === 'announce') {
        this.#event(this.#lounge().id, fx.text.slice(0, 200), sid);
      } else if (fx.type === 'schedule') {
        if (!Number.isFinite(fx.at) || !fx.action) continue;
        const key = fx.key ? `${sid}:${fx.key}` : null;
        if (key) this.meta.jobs = this.meta.jobs.filter((j) => j.key !== key);
        this.meta.jobs.push({ id: rid('j'), key, spaceId: sid, at: Math.max(fx.at, Date.now() + 1000), action: fx.action, params: fx.params || {} });
        if (this.meta.jobs.length > 500) this.meta.jobs = this.meta.jobs.slice(-500);
        jobsChanged = true;
      } else if (fx.type === 'cancel') {
        const key = `${sid}:${fx.key}`;
        const before = this.meta.jobs.length;
        this.meta.jobs = this.meta.jobs.filter((j) => j.key !== key);
        jobsChanged ||= before !== this.meta.jobs.length;
      }
    }
    if (jobsChanged) {
      this.#save();
      this.#armWake();
    }
  }

  #armWake() {
    const next = this.meta.jobs.reduce((m, j) => (m === null || j.at < m ? j.at : m), null);
    this.setWake(next);
  }

  // Called by the runtime's alarm/timer.
  runDue() {
    if (!this.meta) return;
    const now = Date.now();
    const due = this.meta.jobs.filter((j) => j.at <= now).sort((a, b) => a.at - b.at);
    if (!due.length) return this.#armWake();
    this.meta.jobs = this.meta.jobs.filter((j) => j.at > now);
    this.#save();
    for (const j of due) {
      try {
        if (j.action === '__agent_task') this.agent?.runTask(j.params.taskId);
        else if (this.space(j.spaceId) && this.apps.has(j.spaceId)) this.act(null, j.spaceId, j.action, j.params, { system: true });
      } catch (e) {
        this.log.warn?.(`scheduled ${j.action} failed: ${e.message}`);
      }
    }
    this.#armWake();
  }

  // ---------- drafts (AI-built apps) ----------

  async createDraft(user, { prompt, spaceId, templateId }) {
    if (!this.ai) throw new HttpError('AI is not configured on this server', 503);
    const text = cleanText(prompt, 2000);
    if (!text) throw new HttpError('Describe what the space should do');
    // Change a space's app, remix a template into a new space, or start fresh.
    const base = spaceId ? this.apps.get(spaceId)?.def : templateId ? builtinApp(templateId) : null;
    if (spaceId && !base) throw new HttpError('That space has no app to change');
    if (templateId && !spaceId && !base) throw new HttpError('Unknown template');
    let built;
    try {
      built = await this.ai.buildApp({
        prompt: text, base, members: this.meta.members.map((m) => ({ id: m.id, name: m.name })),
        groupName: this.meta.group.name, tz: this.meta.group.tz,
      });
    } catch (e) {
      this.log.warn?.(`build failed: ${e.message}`);
      throw new HttpError(/cut off|timeout|aborted/i.test(e.message) ? 'The builder ran out of room — try a simpler description' : `The builder hit a problem: ${e.message.slice(0, 120)}`, 502);
    }
    const draft = {
      id: rid('d'), groupId: this.gid, spaceId: spaceId || null, prompt: text, createdBy: user.id, createdAt: Date.now(),
      name: built.name, emoji: built.emoji, description: built.description, logic: built.logic, html: built.html,
      playtest: built.playtest,
    };
    this.store.saveDraft(draft);
    this.previews.delete(draft.id);
    return draft;
  }

  draftPublic(d, origin) {
    let tools = [];
    try { tools = this.#previewFor(d.id).tools; } catch { /* broken draft */ }
    return {
      id: d.id, groupId: this.gid, spaceId: d.spaceId, name: d.name, emoji: d.emoji, description: d.description,
      tools, playtest: d.playtest, createdAt: d.createdAt, previewUrl: null, origin,
    };
  }

  loadDraft(id) {
    const d = this.store.loadDraft(id);
    if (!d) throw new HttpError('No such draft', 404);
    return d;
  }

  #previewFor(did) {
    let p = this.previews.get(did);
    if (p) return p;
    const d = this.loadDraft(did);
    const def = { id: `gen-${d.id}`, name: d.name, emoji: d.emoji, version: 1, description: d.description, source: 'generated', logic: d.logic, html: d.html };
    const meta = this.sandbox.meta(d.logic);
    const tools = meta.actions.filter((a) => a.hasRun).map(({ hasRun, ...t }) => t);
    const r = this.sandbox.init(d.logic, this.ctxFor(null));
    p = { def, tools, st: { state: r.state, version: 1, summary: r.summary, attention: [] } };
    this.previews.set(did, p);
    return p;
  }

  #actPreview(actor, did, action, params) {
    const p = this.#previewFor(did);
    const tool = p.tools.find((t) => t.name === action);
    if (!tool) throw new HttpError(`Unknown action "${action}"`);
    const v = validateParams(tool.params, params, { actorId: actor?.id, memberIds: this.meta.members.map((m) => m.id) });
    if (v.error) throw new HttpError(v.error);
    try {
      const r = this.sandbox.act(p.def.logic, p.st.state, action, v.params, this.ctxFor(actor));
      p.st = { state: r.state, version: p.st.version + 1, summary: r.summary, attention: this.#cleanAttention(did, r.attention) };
    } catch (e) {
      throw new HttpError(e.message, e.userError ? 409 : 500);
    }
    this.#broadcastState(did, p.st, actor?.id || null, action);
    return { ...p.st };
  }

  publishDraft(user, did, { spaceId, name, emoji } = {}) {
    const d = this.loadDraft(did);
    const target = spaceId || d.spaceId;
    if (target) {
      this.#mustSpace(target);
      const def = { id: `gen-${d.id}`, name: d.name, emoji: d.emoji, description: d.description, source: 'generated', logic: d.logic, html: d.html };
      return this.#replaceApp(user, target, def);
    }
    return this.createSpace(user, { appId: did, name: name || d.name, emoji: emoji || d.emoji });
  }

  // The pinned page HTML for a space or a draft preview.
  pageFor(sid) {
    if (String(sid).startsWith('d_')) return this.#previewFor(sid).def;
    const a = this.apps.get(sid);
    if (!a) throw new HttpError('This space has no app', 404);
    return a.def;
  }

  // ---------- messages ----------

  #nextSeq(sid) {
    this.meta.seqs[sid] = (this.meta.seqs[sid] || 0) + 1;
    return this.meta.seqs[sid];
  }

  #append(msg) {
    this.store.addMessage(msg);
    const list = this.recent.get(msg.spaceId) || [];
    list.push(msg);
    if (list.length > RECENT) list.splice(0, list.length - RECENT);
    this.recent.set(msg.spaceId, list);
    this.#save();
    this.broadcast({ t: 'message', message: msg });
  }

  findMessage(sid, mid) {
    const cached = (this.recent.get(sid) || []).find((m) => m.id === mid);
    if (cached) return cached;
    return this.store.message(sid, mid);
  }

  // Replace fields of a message and broadcast it (clients replace by id).
  patchMessage(sid, mid, patch, { quiet = false } = {}) {
    const m = this.findMessage(sid, mid);
    if (!m) throw new HttpError('No such message', 404);
    for (const [k, v] of Object.entries(patch)) {
      if (v === null || (Array.isArray(v) && !v.length && (k === 'buttons'))) delete m[k];
      else m[k] = v;
    }
    this.store.updateMessage(m);
    const list = this.recent.get(sid) || [];
    const i = list.findIndex((x) => x.id === mid);
    if (i >= 0) list[i] = m;
    this.broadcast({ t: 'message', message: m });
    if (!quiet) this.#save();
    return m;
  }

  // A message from the group's agent, optionally with a card and buttons.
  agentMessage(sid, text, { card = null, buttons = null } = {}) {
    const space = this.#mustSpace(sid);
    const msg = { id: rid('m'), spaceId: sid, seq: this.#nextSeq(sid), kind: 'agent', agent: true, userId: null, text: cleanText(text, 2000), media: null, createdAt: Date.now(), sharedBy: null, ref: null };
    if (card) msg.card = card;
    if (buttons?.length) msg.buttons = buttons;
    this.#append(msg);
    const name = this.agent?.settings().name || 'Shout';
    if (msg.text || card?.type === 'approval') this.#pushMessage({ id: 'agent', name }, space, { ...msg, text: msg.text || `needs approval: ${card.title}` });
    return msg;
  }

  // Toggle a reaction. who: member id or "agent". only: add (never remove).
  react(who, sid, mid, emoji, { only = false } = {}) {
    this.#mustSpace(sid);
    const e = cleanText(emoji, 8);
    if (!e) throw new HttpError('Pick an emoji');
    const m = this.findMessage(sid, mid);
    if (!m) throw new HttpError('No such message', 404);
    const reactions = { ...(m.reactions || {}) };
    const list = new Set(reactions[e] || []);
    if (list.has(who)) { if (!only) list.delete(who); } else list.add(who);
    if (list.size) reactions[e] = [...list]; else delete reactions[e];
    return this.patchMessage(sid, mid, { reactions });
  }

  async press(user, sid, mid, buttonId) {
    const m = this.findMessage(sid, mid);
    if (!m || !m.buttons?.some((b) => b.id === buttonId)) throw new HttpError('That button is gone', 404);
    if (m.card && m.card.status && m.card.status !== 'pending') throw new HttpError('Already decided');
    if (!this.agent) throw new HttpError('No agent here');
    await this.agent.press(user, sid, m, buttonId);
    return this.findMessage(sid, mid);
  }

  sourceOf(sid) {
    const a = this.apps.get(sid);
    if (!a) throw new HttpError('This space has no app', 404);
    return { name: a.def.name, emoji: a.def.emoji, version: a.def.version, source: a.def.source, logic: a.def.logic, html: a.def.html };
  }

  #event(sid, text, ref = null) {
    const msg = { id: rid('m'), spaceId: sid, seq: this.#nextSeq(sid), kind: 'event', userId: null, text, media: null, createdAt: Date.now(), sharedBy: null, ref };
    this.#append(msg);
    return msg;
  }

  postMessage(user, sid, { text, media } = {}) {
    const s = this.#mustSpace(sid);
    const t = cleanText(text, 4000);
    const m = media && typeof media === 'object' && typeof media.url === 'string'
      ? { url: media.url, type: media.type === 'video' ? 'video' : 'image', mime: String(media.mime || ''), size: Number(media.size) || 0,
          width: media.width ?? null, height: media.height ?? null, durationMs: media.durationMs ?? null }
      : null;
    if (!t && !m) throw new HttpError('Message is empty');
    const msg = { id: rid('m'), spaceId: sid, seq: this.#nextSeq(sid), kind: m ? 'media' : 'text', userId: user.id, text: t, media: m, createdAt: Date.now(), sharedBy: null, ref: null };
    this.#append(msg);
    this.#markRead(user.id, sid, msg.seq);
    this.#pushMessage(user, s, msg);
    this.agent?.onHumanMessage(user, s, msg);
    return msg;
  }

  #pushMessage(sender, space, msg) {
    const online = this.#onlineSet();
    const now = Date.now();
    const ids = this.meta.members
      .map((m) => m.id)
      .filter((id) => id !== sender.id && !online.has(id) && !this.meta.muted?.[id]?.[space.id])
      .filter((id) => {
        const k = `${id}:${space.id}`;
        if (now - (this.lastPush.get(k) || 0) < PUSH_GAP_MS) return false;
        this.lastPush.set(k, now);
        return true;
      });
    if (!ids.length) return;
    const body = msg.kind === 'media' ? `${sender.name} sent a ${msg.media.type}` : `${sender.name}: ${msg.text}`;
    const title = space.kind === 'lounge' ? `${this.meta.group.emoji} ${this.meta.group.name}` : `${space.emoji} ${space.name} · ${this.meta.group.name}`;
    this.notifyUsers(ids, { title, body: body.slice(0, 180), gid: this.gid, sid: space.id }).catch(() => {});
  }

  history(sid, before, limit = 50) {
    this.#mustSpace(sid);
    const n = Math.min(Math.max(Number(limit) || 50, 1), 100);
    const rows = this.store.messages(sid, Number(before) || null, n + 1);
    const hasMore = rows.length > n;
    return { messages: hasMore ? rows.slice(1) : rows, hasMore };
  }

  #markRead(uid, sid, seq) {
    this.meta.reads[uid] ||= {};
    if ((this.meta.reads[uid][sid] || 0) < seq) this.meta.reads[uid][sid] = seq;
  }

  // ---------- AI whispers ----------

  async ask(user, sid, text) {
    this.#mustSpace(sid);
    const q = cleanText(text, 1000);
    if (!q) throw new HttpError('Ask something');
    const id = rid('w');
    let reply;
    if (this.agent?.available) {
      reply = await this.agent.turn({ spaceId: sid, user, trigger: 'whisper', text: `${user.name} asks you privately: ${q}`, privateReply: true });
    } else if (this.ai) {
      reply = await this.ai.ask(this, user, sid, q);
    } else {
      reply = { text: "AI isn't set up on this server yet. You can still do anything with the / commands and chips.", actions: [] };
    }
    const whisper = { id, spaceId: sid, text: reply.text, actions: reply.actions || [], createdAt: Date.now() };
    this.whispers.set(id, { ...whisper, userId: user.id, question: q });
    for (const [k, w] of this.whispers) if (Date.now() - w.createdAt > 3600000) this.whispers.delete(k);
    return whisper;
  }

  share(user, whisperId) {
    const w = this.whispers.get(whisperId);
    if (!w || w.userId !== user.id) throw new HttpError('That whisper has expired', 404);
    this.whispers.delete(whisperId);
    const msg = { id: rid('m'), spaceId: w.spaceId, seq: this.#nextSeq(w.spaceId), kind: 'ai', userId: null, text: w.text, media: null, createdAt: Date.now(), sharedBy: user.id, ref: null };
    this.#append(msg);
    return msg;
  }

  // ---------- views of the group ----------

  groupInfo() { return { ...this.meta.group }; }

  #onlineSet() {
    const s = new Set();
    for (const c of this.conns) if (!c.viewSpaceId) s.add(c.userId);
    return s;
  }

  snapshot(userId, viewSpaceId = null) {
    const me = this.member(userId);
    const base = { t: 'snapshot', group: this.groupInfo(), me: me ? { id: me.id, name: me.name, color: me.color, avatarUrl: me.avatarUrl } : null, members: this.meta.members, online: [...this.#onlineSet()], agent: this.agent ? this.agent.info() : null };
    if (viewSpaceId) {
      if (String(viewSpaceId).startsWith('d_')) {
        const p = this.#previewFor(viewSpaceId);
        const d = this.loadDraft(viewSpaceId);
        const space = { id: viewSpaceId, groupId: this.gid, kind: 'space', name: d.name, emoji: d.emoji, app: { id: p.def.id, name: d.name, emoji: d.emoji, version: 1, description: d.description, source: 'generated', tools: p.tools }, createdBy: d.createdBy, createdAt: d.createdAt, archived: false, preview: true };
        return { ...base, spaces: [space], states: { [viewSpaceId]: { ...p.st } }, messages: {}, reads: {} };
      }
      const s = this.#mustSpace(viewSpaceId);
      return { ...base, spaces: [this.publicSpace(s)], states: { [s.id]: this.stateOf(s.id) }, messages: {}, reads: {} };
    }
    const spaces = this.meta.spaces.filter((s) => !s.archived);
    return {
      ...base,
      spaces: spaces.map((s) => this.publicSpace(s)),
      states: Object.fromEntries(spaces.filter((s) => this.apps.has(s.id)).map((s) => [s.id, this.stateOf(s.id)])),
      messages: Object.fromEntries(spaces.map((s) => [s.id, this.recent.get(s.id) || []])),
      reads: this.meta.reads[userId] || {},
    };
  }

  // For GET /api/me and /api/home.
  summaryFor(userId) {
    const spaces = this.meta.spaces.filter((s) => !s.archived);
    let last = null;
    for (const s of spaces) {
      const list = (this.recent.get(s.id) || []).filter((m) => m.kind !== 'event' || s.kind === 'lounge');
      const m = list[list.length - 1];
      if (m && (!last || m.createdAt > last.createdAt)) last = m;
    }
    const attention = [];
    for (const s of spaces) for (const a of this.states.get(s.id)?.attention || []) if (a.userId === userId) attention.push({ ...a, spaceName: s.name, spaceEmoji: s.emoji, groupName: this.meta.group.name });
    let unread = 0;
    const reads = this.meta.reads[userId] || {};
    for (const s of spaces) unread += Math.max(0, (this.meta.seqs[s.id] || 0) - (reads[s.id] || 0));
    return {
      group: {
        id: this.gid, name: this.meta.group.name, emoji: this.meta.group.emoji, inviteCode: this.meta.group.inviteCode,
        memberCount: this.meta.members.length,
        members: this.meta.members.slice(0, 8).map((m) => ({ id: m.id, name: m.name, color: m.color, avatarUrl: m.avatarUrl })),
        spaces: spaces.map((s) => ({ id: s.id, name: s.name, emoji: s.emoji, kind: s.kind, appId: this.apps.get(s.id)?.def.id || null, summary: this.states.get(s.id)?.summary || '' })),
        lastMessage: last ? { text: last.kind === 'media' ? `sent a ${last.media?.type || 'file'}` : last.text, userName: last.userId ? this.member(last.userId)?.name || 'Someone' : (last.kind === 'ai' ? 'Shout' : ''), at: last.createdAt } : null,
        unread,
      },
      attention,
    };
  }

  // ---------- live connections ----------
  // conn: { id, userId, viewSpaceId, send(obj) }

  connect(conn, { silent = false } = {}) {
    const wasOnline = this.#onlineSet().has(conn.userId);
    this.conns.add(conn);
    if (!silent) {
      try {
        conn.send(this.snapshot(conn.userId, conn.viewSpaceId));
      } catch (e) {
        conn.send({ t: 'error', error: e.message });
      }
    }
    if (!conn.viewSpaceId && !wasOnline) this.broadcast({ t: 'presence', online: [...this.#onlineSet()] });
  }

  disconnect(conn) {
    this.conns.delete(conn);
    if (!conn.viewSpaceId && !this.#onlineSet().has(conn.userId)) this.broadcast({ t: 'presence', online: [...this.#onlineSet()] });
  }

  broadcast(obj, filter = null) {
    for (const c of this.conns) {
      if (c.viewSpaceId) continue;
      if (filter && !filter(c)) continue;
      try { c.send(obj); } catch { /* dead socket; runtime will clean up */ }
    }
  }

  #broadcastState(sid, st, by, action, via = null) {
    const msg = { t: 'state', spaceId: sid, state: { state: st.state, version: st.version, summary: st.summary, attention: st.attention }, by, action, via };
    for (const c of this.conns) {
      if (c.viewSpaceId && c.viewSpaceId !== sid) continue;
      if (!c.viewSpaceId && String(sid).startsWith('d_')) continue;
      try { c.send(msg); } catch { /* ignore */ }
    }
  }

  // A WebSocket message from a client.
  async handle(conn, msg) {
    const user = this.member(conn.userId);
    const reply = (ok, extra) => msg?.clientId && conn.send({ t: 'ack', clientId: msg.clientId, ok, ...extra });
    if (!user) return conn.send({ t: 'error', error: 'Not a member of this group' });
    try {
      if (!msg || typeof msg !== 'object') return;
      if (msg.t === 'ping') return conn.send({ t: 'pong' });
      if (conn.viewSpaceId && msg.t !== 'act') throw new HttpError('Not allowed from a pinned page');
      switch (msg.t) {
        case 'send': return reply(true, { result: this.postMessage(user, msg.spaceId, msg) });
        case 'act': {
          const sid = conn.viewSpaceId || msg.spaceId;
          return reply(true, { result: this.act(user, sid, msg.action, msg.params || {}) });
        }
        case 'ask': return reply(true, { result: await this.ask(user, msg.spaceId, msg.text) });
        case 'share': return reply(true, { result: this.share(user, msg.whisperId) });
        case 'history': return reply(true, { result: this.history(msg.spaceId, msg.before, msg.limit) });
        case 'react': return reply(true, { result: this.react(user.id, msg.spaceId, msg.messageId, msg.emoji) });
        case 'press': return reply(true, { result: await this.press(user, msg.spaceId, msg.messageId, msg.buttonId) });
        case 'read':
          if (this.space(msg.spaceId)) { this.#markRead(user.id, msg.spaceId, Number(msg.seq) || 0); this.#save(); }
          return;
        case 'typing':
          if (this.space(msg.spaceId)) this.broadcast({ t: 'typing', spaceId: msg.spaceId, userId: user.id }, (c) => c.userId !== user.id);
          return;
        default:
          throw new HttpError(`Unknown message type ${msg.t}`);
      }
    } catch (e) {
      reply(false, { error: e.message || 'Something went wrong' });
    }
  }

  setMuted(userId, sid, muted) {
    this.meta.muted ||= {};
    this.meta.muted[userId] ||= {};
    if (muted) this.meta.muted[userId][sid] = true;
    else delete this.meta.muted[userId][sid];
    this.#save();
  }
}
