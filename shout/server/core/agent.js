// The group agent (docs/AGENT.md): one per group. It answers in the chat when
// addressed, reacts and occasionally offers help, uses the group's apps on the
// asker's behalf, browses with a sandboxed computer, asks for approval before
// anything with consequences, uses vault secrets without seeing them, runs
// scheduled tasks and keeps a little memory.
import { rid, cleanText, truncateJson, tzOffsetMinutes, HttpError } from './util.js';
import { seal, unseal, SECRET_NAME } from './vault.js';
import { runComputer, shortUrl } from './computer.js';
import { BUILTIN_APPS } from './builtin-apps.gen.js';

export const AGENT_DEFAULTS = { name: 'Shout', emoji: '✦', mode: 'helpful', allowedHosts: [], memory: [] };
const REACTIONS = ['👍', '❤️', '😂', '🔥', '⛳', '👏', '🎉', '🙌', '😮'];
const OFFER_GAP_MS = 3 * 3600 * 1000;
const APPROVAL_TTL_MS = 24 * 3600 * 1000;
const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

// Next run of a schedule after `after`, in the group's time zone.
export function nextRun(s, tz, after = Date.now()) {
  if (s.every === 'once') return Number(s.at) > after ? Number(s.at) : null;
  const off = tzOffsetMinutes(tz, after) * 60000;
  const local = new Date(after + off);
  const minute = Number(s.minute) || 0;
  if (s.every === 'hour') {
    let t = Date.UTC(local.getUTCFullYear(), local.getUTCMonth(), local.getUTCDate(), local.getUTCHours(), minute) - off;
    if (t <= after) t += 3600000;
    return t;
  }
  let t = Date.UTC(local.getUTCFullYear(), local.getUTCMonth(), local.getUTCDate(), Number(s.hour) || 9, minute) - off;
  if (s.every === 'week') {
    const want = Number(s.weekday) || 0;
    const have = new Date(t + off).getUTCDay();
    t += ((want - have + 7) % 7) * 86400000;
    if (t <= after) t += 7 * 86400000;
  } else if (t <= after) t += 86400000;
  return t;
}

export class GroupAgent {
  // deps: { llm, computer (driver|null), saveMedia(bytes, type) → url, log, allowPrivateHosts }
  constructor(engine, deps) {
    this.engine = engine;
    this.llm = deps.llm;
    this.computer = deps.computer || null;
    this.saveMedia = deps.saveMedia || (async () => null);
    this.log = deps.log || console;
    this.allowPrivateHosts = deps.allowPrivateHosts || [];
    this.busy = null;
    this.queues = new Map();
    this.ambientTimers = new Map();
  }

  get available() { return !!this.llm?.available(); }
  get meta() { return this.engine.meta; }

  settings() {
    const a = (this.meta.agent ||= { ...AGENT_DEFAULTS });
    for (const [k, v] of Object.entries(AGENT_DEFAULTS)) if (a[k] === undefined) a[k] = Array.isArray(v) ? [...v] : v;
    return a;
  }

  info() {
    const s = this.settings();
    return { name: s.name, emoji: s.emoji, mode: this.available ? s.mode : 'off', busy: this.busy };
  }

  publicSettings() {
    const s = this.settings();
    return { name: s.name, emoji: s.emoji, mode: s.mode, allowedHosts: s.allowedHosts, memory: s.memory, available: this.available, computer: !!this.computer };
  }

  update({ name, emoji, mode, allowedHosts, memory }) {
    const s = this.settings();
    if (name !== undefined) s.name = cleanText(name, 24).replace(/[^\p{L}\p{N} _-]/gu, '') || s.name;
    if (emoji !== undefined) s.emoji = cleanText(emoji, 8) || s.emoji;
    if (mode !== undefined && ['off', 'quiet', 'helpful'].includes(mode)) s.mode = mode;
    if (Array.isArray(memory)) s.memory = memory.map((m) => cleanText(m, 160)).filter(Boolean).slice(0, 40);
    if (Array.isArray(allowedHosts)) s.allowedHosts = allowedHosts.map((h) => String(h).trim().toLowerCase()).filter((h) => /^[a-z0-9.-]+(:\d+)?$/.test(h)).slice(0, 30);
    this.engine.saveMeta();
    this.#broadcastInfo();
    return this.publicSettings();
  }

  #broadcastInfo() { this.engine.broadcast({ t: 'agent', agent: this.info() }); }

  #setBusy(spaceId, text) {
    this.busy = spaceId ? { spaceId, text } : null;
    this.#broadcastInfo();
  }

  // ---------- vault ----------

  listSecrets() {
    return Object.entries(this.meta.secrets || {}).map(([name, s]) => ({ name, description: s.description, createdBy: s.createdBy, createdAt: s.createdAt }));
  }

  async addSecret(user, { name, value, description }) {
    const n = String(name || '').trim().toLowerCase();
    if (!SECRET_NAME.test(n)) throw new HttpError('Name must be lowercase letters, numbers and _ (e.g. golf_member)');
    if (!value || String(value).length > 2000) throw new HttpError('A value is required');
    this.meta.secrets ||= {};
    this.meta.secrets[n] = { ...(await seal(this.engine.config.secret, this.engine.gid, n, value)), description: cleanText(description, 120), createdBy: user.id, createdAt: Date.now() };
    this.engine.saveMeta();
    this.#log({ trigger: 'vault', by: user.id, summary: `${user.name} added secret "${n}"`, steps: [] });
    return { ok: true };
  }

  removeSecret(name) {
    if (this.meta.secrets?.[name]) { delete this.meta.secrets[name]; this.engine.saveMeta(); }
    return { ok: true };
  }

  async #openSecrets() {
    const out = new Map();
    for (const [name, s] of Object.entries(this.meta.secrets || {})) {
      try { out.set(name, await unseal(this.engine.config.secret, this.engine.gid, name, s)); } catch { /* wrong key */ }
    }
    return out;
  }

  // ---------- tasks ----------

  listTasks() { return (this.meta.agentTasks || []).map((t) => ({ ...t })); }

  cancelTask(id) {
    this.meta.agentTasks = (this.meta.agentTasks || []).filter((t) => t.id !== id);
    this.engine.cancelJob(`agent:task:${id}`);
    this.engine.saveMeta();
    return { ok: true };
  }

  #scheduleTask(task) {
    task.next = nextRun(task.schedule, this.meta.group.tz);
    if (task.next) this.engine.scheduleJob({ key: `agent:task:${task.id}`, spaceId: task.spaceId, at: task.next, action: '__agent_task', params: { taskId: task.id } });
  }

  // "Run now" from the agent settings: same as the schedule firing, without moving it.
  runTaskNow(taskId) {
    const task = (this.meta.agentTasks || []).find((t) => t.id === taskId);
    if (!task) throw new HttpError('No such task', 404);
    const user = this.engine.member(task.createdBy) || this.meta.members[0];
    task.lastRun = Date.now();
    this.engine.saveMeta();
    this.#enqueue(task.spaceId, () => this.turn({ spaceId: task.spaceId, user, trigger: 'task', text: `Scheduled task (set up by ${user.name}, run now by request): ${task.prompt}` }));
  }

  runTask(taskId) {
    const task = (this.meta.agentTasks || []).find((t) => t.id === taskId);
    if (!task) return;
    task.lastRun = Date.now();
    if (task.schedule.every === 'once') this.meta.agentTasks = this.meta.agentTasks.filter((t) => t.id !== taskId);
    else this.#scheduleTask(task);
    this.engine.saveMeta();
    const user = this.engine.member(task.createdBy) || this.meta.members[0];
    if (!this.engine.space(task.spaceId) || !user || this.settings().mode === 'off') return;
    this.#enqueue(task.spaceId, () => this.turn({ spaceId: task.spaceId, user, trigger: 'task', text: `Scheduled task (set up by ${user.name}): ${task.prompt}` }));
  }

  // ---------- activity ----------

  #log(run) {
    this.meta.agentLog ||= [];
    this.meta.agentLog.unshift({ id: rid('r'), at: Date.now(), ...run });
    if (this.meta.agentLog.length > 60) this.meta.agentLog.length = 60;
    this.engine.saveMeta();
  }

  activity() { return this.meta.agentLog || []; }

  // ---------- triggers ----------

  isAddressed(text) {
    const n = escapeRe(this.settings().name);
    return new RegExp(`(^|[^\\w@])@${n}\\b`, 'i').test(text) || new RegExp(`^\\s*(hey\\s+|hi\\s+|oi\\s+|yo\\s+)?${n}\\b`, 'i').test(text);
  }

  // Called by the engine after a person posts a message.
  onHumanMessage(user, space, msg) {
    const mode = this.settings().mode;
    if (!this.available || mode === 'off' || !msg.text) return;
    if (this.isAddressed(msg.text)) {
      this.#enqueue(space.id, () => this.turn({ spaceId: space.id, user, trigger: 'mention', text: msg.text, messageId: msg.id }));
      return;
    }
    if (mode !== 'helpful') return;
    clearTimeout(this.ambientTimers.get(space.id));
    this.ambientTimers.set(space.id, setTimeout(() => {
      this.ambientTimers.delete(space.id);
      this.#enqueue(space.id, () => this.ambient(space.id));
    }, 2500));
  }

  #enqueue(spaceId, fn) {
    const prev = this.queues.get(spaceId) || Promise.resolve();
    const next = prev.then(fn).catch((e) => this.log.warn?.(`agent: ${e.message}`));
    this.queues.set(spaceId, next);
    return next;
  }

  // Wait for every queued turn (tests and graceful shutdown).
  async idle() {
    for (let i = 0; i < 20; i++) {
      const all = [...this.queues.values()];
      await Promise.all(all);
      if (all.length === this.queues.size && !this.ambientTimers.size) return;
      await new Promise((r) => setTimeout(r, 50));
    }
  }

  // A quick, cheap look at the conversation: maybe react, maybe offer help.
  async ambient(spaceId) {
    const space = this.engine.space(spaceId);
    if (!space) return;
    const recent = this.engine.history(spaceId, null, 14).messages.filter((m) => m.kind !== 'event');
    if (!recent.length) return;
    const st = (this.meta.agentAmbient ||= {})[spaceId] ||= { sinceReact: 99, lastOffer: 0, offers: [] };
    const humanSince = recent.filter((m) => m.userId && m.seq > (st.lastSeq || 0)).length;
    st.sinceReact += humanSince;
    st.lastSeq = recent[recent.length - 1].seq;
    const canReact = st.sinceReact >= 3;
    const canOffer = Date.now() - st.lastOffer > OFFER_GAP_MS;
    if (!canReact && !canOffer) return;
    const s = this.settings();
    const lines = recent.map((m) => `[${m.id}] ${this.#author(m)}: ${m.text || (m.media ? `[${m.media.type}]` : '')}`).join('\n');
    const system = [
      `You are ${s.name}, an AI agent living in the friend group chat "${this.meta.group.name}" (space "${space.name}"). You are not being addressed directly.`,
      'Decide whether to react to the latest message with one emoji and whether to offer help. Be a good mate, not a bot: react now and then, offer when it would genuinely save the group effort.',
      s.memory.length ? `What you know about this group:\n${s.memory.map((m) => `- ${m}`).join('\n')}` : '',
      canReact ? `React only when something is genuinely funny, exciting, an achievement, or plans are firming up. Allowed emoji: ${REACTIONS.join(' ')}.` : 'Do not react this time.',
      canOffer ? `Offer when people are planning something you can actually do for them: booking tee times or tables (you have a web browser and the group's details), finding clothes or gear, organising rounds/rotations with the group's apps, reminders or recurring checks, or building a small app. If someone floats a plan (e.g. "golf Saturday?") and others are keen, offer to book or organise it. Never offer twice for the same thing. Earlier offers: ${st.offers.slice(-3).join(' | ') || 'none'}.` : 'Do not offer this time.',
      'Reply with JSON: {"react": {"message_id": "...", "emoji": "..."} or null, "offer": {"text": "one short friendly sentence ending with a question", "button": "2-4 words", "task": "the full instruction you would carry out if they tap the button, with the details from the chat"} or null}',
    ].join('\n');
    let out;
    try {
      out = await this.llm.json({ system, user: lines, maxTokens: 1500, model: this.llm.cfg.fastModel });
    } catch (e) {
      this.log.warn?.(`ambient: ${e.message}`);
      return;
    }
    this.log.info?.(`agent ambient [${space.name}]: ${JSON.stringify(out).slice(0, 300)}`);
    if (canReact && out?.react?.message_id && REACTIONS.includes(out.react.emoji)) {
      const m = recent.find((x) => x.id === out.react.message_id && x.userId);
      if (m) {
        this.engine.react('agent', spaceId, m.id, out.react.emoji, { only: true });
        st.sinceReact = 0;
      }
    }
    if (canOffer && out?.offer?.text && out.offer.task) {
      const text = cleanText(out.offer.text, 240);
      const msg = this.engine.agentMessage(spaceId, text, { buttons: [{ id: 'go', label: cleanText(out.offer.button || 'Yes please', 24), style: 'primary' }] });
      (this.meta.offers ||= {})[msg.id] = { prompt: cleanText(out.offer.task, 800), spaceId, at: Date.now() };
      st.lastOffer = Date.now();
      st.offers.push(text);
      if (st.offers.length > 10) st.offers.shift();
    }
    this.engine.saveMeta();
  }

  // A member tapped a button on an agent message.
  async press(user, spaceId, msg, buttonId) {
    const offer = this.meta.offers?.[msg.id];
    if (offer) {
      delete this.meta.offers[msg.id];
      this.engine.patchMessage(spaceId, msg.id, { buttons: [], card: null, pressedBy: user.id });
      this.engine.saveMeta();
      this.#enqueue(spaceId, () => this.turn({ spaceId, user, trigger: 'offer', text: `${user.name} tapped "${msg.buttons?.[0]?.label || 'Yes'}" on your offer ("${msg.text}"). Do this: ${offer.prompt}` }));
      return;
    }
    const ap = Object.values(this.meta.approvals || {}).find((a) => a.messageId === msg.id);
    if (ap) {
      if (ap.status !== 'pending') throw new HttpError('Already decided');
      if (Date.now() - ap.createdAt > APPROVAL_TTL_MS) {
        ap.status = 'expired';
        this.engine.patchMessage(spaceId, msg.id, { card: { ...msg.card, status: 'expired' } });
        this.engine.saveMeta();
        throw new HttpError('That approval expired — ask again');
      }
      ap.status = buttonId === 'approve' ? 'approved' : 'declined';
      ap.decidedBy = user.id;
      ap.decidedAt = Date.now();
      this.engine.patchMessage(spaceId, msg.id, { card: { ...msg.card, status: ap.status, by: user.id } });
      this.engine.saveMeta();
      const requester = this.engine.member(ap.requestedBy) || user;
      if (ap.status === 'approved') {
        this.#enqueue(spaceId, () => this.turn({
          spaceId, user: requester, trigger: 'approval',
          text: `${user.name} APPROVED request ${ap.id}: "${ap.title}". Plan: ${ap.plan}. Site: ${ap.site}. Carry out exactly this plan now with use_computer mode "act" and approval_id "${ap.id}", then record the result in the right app and tell the group.`,
        }));
      } else {
        this.engine.agentMessage(spaceId, `No worries, I won't go ahead with that.`);
      }
      return;
    }
    const build = this.meta.agentBuilds?.[msg.id];
    if (build) {
      delete this.meta.agentBuilds[msg.id];
      if (buttonId === 'publish') {
        const space = this.engine.publishDraft(user, build.draftId, { spaceId: build.spaceId || undefined });
        this.engine.patchMessage(spaceId, msg.id, { card: { ...msg.card, status: 'done', by: user.id, lines: [...(msg.card?.lines || []), `${build.spaceId ? 'Updated' : 'Added'} ${space.emoji} ${space.name}`] } });
      } else {
        this.engine.patchMessage(spaceId, msg.id, { card: { ...msg.card, status: 'declined', by: user.id } });
      }
      this.engine.saveMeta();
      return;
    }
    throw new HttpError('That button has nothing to do any more');
  }

  #author(m) {
    if (m.userId) return this.engine.member(m.userId)?.name || 'Someone';
    if (m.kind === 'agent' || m.kind === 'ai') return this.settings().name;
    return '•';
  }

  // ---------- a full turn ----------

  async turn({ spaceId, user, trigger, text, privateReply = false }) {
    if (!this.available) return { text: "AI isn't set up on this server.", actions: [] };
    const space = this.engine.space(spaceId);
    const s = this.settings();
    const run = { spaceId, trigger, by: user.id, summary: '', steps: [] };
    const actions = [];
    const ctx = { user, spaceId, privateReply, awaiting: false };
    this.#setBusy(spaceId, 'thinking…');
    try {
      const { tools, handlers } = this.#tools(ctx, run, actions);
      const messages = [{ role: 'user', content: this.#context(space, user, text) }];
      let final = '';
      for (let round = 0; round < 10; round++) {
        const r = await this.llm.chatTools({ system: this.#system(space, user, privateReply), messages, tools, maxTokens: 1400 });
        if (!r.toolCalls.length) { final = r.content; break; }
        messages.push(r.message);
        for (const call of r.toolCalls) {
          const h = handlers.get(call.name);
          let out;
          try {
            out = h ? await h(call.args || {}) : { error: `Unknown tool ${call.name}` };
          } catch (e) {
            out = { error: e.message };
          }
          messages.push({ role: 'tool', tool_call_id: call.id, content: JSON.stringify(out).slice(0, 6000) });
        }
        if (round === 9) final = r.content;
      }
      final = (final || '').trim();
      if (!final) final = actions.some((a) => a.ok) ? 'Done ✓' : '';
      run.summary = `${trigger}: ${(text || '').slice(0, 80)} → ${final.slice(0, 120)}`;
      this.#log(run);
      if (privateReply) return { text: final || 'Done.', actions };
      if (final) this.engine.agentMessage(spaceId, final.slice(0, 1500));
      return { text: final, actions };
    } catch (e) {
      this.log.warn?.(`agent turn failed: ${e.message}`);
      run.summary = `${trigger} failed: ${e.message}`;
      this.#log(run);
      const msg = 'Sorry, my brain glitched. Try me again in a sec.';
      if (!privateReply) this.engine.agentMessage(spaceId, msg);
      return { text: msg, actions };
    } finally {
      this.#setBusy(null);
    }
  }

  #system(space, user, privateReply) {
    const s = this.settings();
    const local = new Date().toLocaleString('en-AU', { timeZone: this.meta.group.tz, weekday: 'long', day: 'numeric', month: 'long', year: 'numeric', hour: 'numeric', minute: '2-digit' });
    const secrets = this.listSecrets();
    return [
      `You are ${s.name}, the AI agent who lives in the friend group chat "${this.meta.group.name}". You're in the "${space.emoji} ${space.name}" ${space.kind === 'lounge' ? '(main chat)' : 'space'}.`,
      `Members: ${this.meta.members.map((m) => `${m.name} (id ${m.id})`).join(', ')}. You're acting for ${user.name}.`,
      `Now: ${local} in ${this.meta.group.tz} (epoch ms ${Date.now()}, UTC offset ${tzOffsetMinutes(this.meta.group.tz)} min). For date-time params compute epoch milliseconds in that time zone.`,
      privateReply ? `This is a private conversation with ${user.name}; your reply goes only to them.` : 'Your final reply is posted in the chat for everyone. Keep it to 1–3 short sentences, warm and a bit cheeky, Australian English. Do not narrate your tools.',
      'What you can do: use the group\'s apps (tools starting with app_), react to messages, create spaces from templates or build new apps, use a computer (a real web browser) to look things up and, with approval, act on websites, schedule tasks, and remember things about the group.',
      'Rules:',
      '- Only do what was asked or is clearly implied. Ask a short question if something important is missing.',
      '- Anything with real-world consequences (booking, buying, submitting a form, contacting someone outside the group) needs approval: research first with use_computer mode "research", then call request_approval with the exact plan, cost and site, then stop and tell the group you need someone to tap Approve.',
      '- When you are told an approval was granted, carry out exactly that plan with use_computer mode "act" and that approval_id.',
      `- Never ask for passwords, member numbers or card details in the chat. Websites get vault secrets via {{secret:NAME}} placeholders, which only the computer can fill. Vault: ${secrets.length ? secrets.map((x) => `${x.name}${x.description ? ` (${x.description})` : ''}`).join(', ') : 'empty'}. If you need one that is missing, ask a member to add it under Group info → ✦ ${s.name} → Vault.`,
      '- After you book or arrange something that belongs in an app (a golf round, a rotation), record it with that app\'s actions (e.g. plan_round with the booked time and reference, then rsvp for each player who is in). If the group has no suitable space yet, create one from a template first.',
      '- Group apps are just apps: if the group wants an app changed or a new one, use build_app.',
      s.memory.length ? `Group memory:\n${s.memory.map((m) => `- ${m}`).join('\n')}` : '',
    ].filter(Boolean).join('\n');
  }

  #context(space, user, text) {
    const e = this.engine;
    const spaces = e.meta.spaces.filter((x) => !x.archived).map((x) => {
      const app = e.apps.get(x.id);
      return `- ${x.emoji} ${x.name} (space ${x.id}${x.kind === 'lounge' ? ', main chat' : ''})${app ? `: app "${app.def.name}" — ${e.stateOf(x.id).summary}` : ''}`;
    }).join('\n');
    const here = e.apps.has(space.id) ? `\nState of ${space.name}: ${truncateJson(e.stateOf(space.id).state, 5000)}` : '';
    const golfLike = e.meta.spaces.filter((x) => x.id !== space.id && e.apps.has(x.id)).map((x) => `State of ${x.name}: ${truncateJson(e.stateOf(x.id).state, 1500)}`).join('\n');
    const recent = e.history(space.id, null, 30).messages.map((m) => `[${m.id}] ${this.#author(m)}: ${m.text || (m.media ? `[${m.media.type}]` : '')}${m.card ? ` [card: ${m.card.title} — ${m.card.status || ''}]` : ''}`).join('\n');
    const tasks = this.listTasks().map((t) => `- ${t.id}: "${t.prompt}" (${t.schedule.every}${t.schedule.every === 'week' ? ` weekday ${t.schedule.weekday}` : ''} next ${new Date(t.next).toISOString()})`).join('\n');
    const templates = BUILTIN_APPS.map((a) => `${a.id} (${a.name}: ${a.description})`).join('; ');
    return [
      `Spaces:\n${spaces}${here}`,
      golfLike ? `Other app states:\n${golfLike}` : '',
      `Templates for create_space: ${templates}; or "chat" for a plain chat space.`,
      tasks ? `Scheduled tasks:\n${tasks}` : '',
      `Recent messages in ${space.name}:\n${recent || '(none)'}`,
      `Now: ${text}`,
    ].filter(Boolean).join('\n\n');
  }

  #tools(ctx, run, actions) {
    const e = this.engine;
    const tools = [];
    const handlers = new Map();
    const add = (def, fn) => { tools.push(def); handlers.set(def.name, fn); };
    const step = (tool, detail, ok = true) => run.steps.push({ tool, detail: String(detail).slice(0, 160), ok });

    // App actions (on behalf of the asker).
    let i = 0;
    for (const sp of e.meta.spaces.filter((x) => !x.archived && e.apps.has(x.id))) {
      for (const t of e.apps.get(sp.id).tools.filter((x) => !x.system)) {
        const name = `app_${i++}_${t.name}`.replace(/[^a-zA-Z0-9_-]/g, '_').slice(0, 64);
        add({ name, description: `[${sp.emoji} ${sp.name}, space ${sp.id}] ${t.title}: ${t.description}`.slice(0, 1000), parameters: t.params }, async (args) => {
          try {
            const st = e.act(ctx.user, sp.id, t.name, args, { via: 'agent' });
            actions.push({ name: t.name, params: args, ok: true, space: sp.id });
            step(`${sp.name}.${t.name}`, JSON.stringify(args));
            return { ok: true, summary: st.summary };
          } catch (err) {
            actions.push({ name: t.name, params: args, ok: false, error: err.message, space: sp.id });
            step(`${sp.name}.${t.name}`, err.message, false);
            return { ok: false, error: err.message };
          }
        });
      }
    }

    add({ name: 'react', description: 'React to a message in this chat with one emoji.', parameters: { type: 'object', properties: { message_id: { type: 'string' }, emoji: { type: 'string', enum: REACTIONS } }, required: ['message_id', 'emoji'] } }, async (a) => {
      e.react('agent', ctx.spaceId, a.message_id, a.emoji, { only: true });
      step('react', a.emoji);
      return { ok: true };
    });

    add({ name: 'create_space', description: 'Create a new space in the group from a template (golf, weekly-video) or a plain chat. Returns the new space id; its app tools are usable on your next turn via run_new_space_action.', parameters: { type: 'object', properties: { template: { type: 'string', enum: [...BUILTIN_APPS.map((a) => a.id), 'chat'] }, name: { type: 'string' }, emoji: { type: 'string' } }, required: ['template'] } }, async (a) => {
      const space = e.createSpace(ctx.user, a.template === 'chat' ? { name: a.name || 'New chat', emoji: a.emoji || '💬' } : { appId: a.template, name: a.name, emoji: a.emoji });
      step('create_space', `${space.emoji} ${space.name}`);
      return { ok: true, space_id: space.id, actions: space.app?.tools.filter((t) => !t.system).map((t) => ({ name: t.name, description: t.description, params: t.params })) || [] };
    });

    add({ name: 'run_new_space_action', description: 'Run an app action in a space created during this turn (or any space) by space id and action name.', parameters: { type: 'object', properties: { space_id: { type: 'string' }, action: { type: 'string' }, params: { type: 'object' } }, required: ['space_id', 'action'] } }, async (a) => {
      try {
        const st = e.act(ctx.user, a.space_id, a.action, a.params || {}, { via: 'agent' });
        actions.push({ name: a.action, params: a.params || {}, ok: true, space: a.space_id });
        step(`${a.space_id}.${a.action}`, JSON.stringify(a.params || {}));
        return { ok: true, summary: st.summary };
      } catch (err) {
        step(`${a.space_id}.${a.action}`, err.message, false);
        return { ok: false, error: err.message };
      }
    });

    add({ name: 'build_app', description: 'Build a new app for the group, or change an existing space\'s app (pass space_id). Runs in the background (a few minutes); the group gets a card to publish it. Use when someone wants a new tool or a change to an app.', parameters: { type: 'object', properties: { request: { type: 'string' }, space_id: { type: 'string' } }, required: ['request'] } }, async (a) => {
      if (!e.ai) return { error: 'App building is not available' };
      const sid = ctx.spaceId;
      const target = a.space_id && e.space(a.space_id) ? a.space_id : null;
      const card = e.agentMessage(sid, '', { card: { type: 'result', title: `Building: ${a.request.slice(0, 60)}`, lines: ['Writing the app…', 'Bots will playtest it before you see it'], status: 'running' } });
      step('build_app', a.request);
      (async () => {
        try {
          const d = await e.createDraft(ctx.user, { prompt: a.request, spaceId: target });
          const targetSpace = target ? e.space(target) : null;
          e.patchMessage(sid, card.id, {
            card: { type: 'result', title: `${d.emoji} ${d.name} is ready`, lines: [d.description, d.playtest.ok ? `✓ ${d.playtest.moves} bot moves, no crashes` : `Bots found: ${d.playtest.errors.slice(0, 2).join('; ')}`], status: 'pending' },
            buttons: [{ id: 'publish', label: targetSpace ? `Update ${targetSpace.name}` : 'Add it', style: 'primary' }, { id: 'discard', label: 'Discard', style: 'default' }],
          });
          (this.meta.agentBuilds ||= {})[card.id] = { draftId: d.id, spaceId: target };
          e.saveMeta();
        } catch (err) {
          e.patchMessage(sid, card.id, { card: { type: 'result', title: 'Build failed', lines: [err.message], status: 'failed' } });
        }
      })();
      return { ok: true, started: true, note: 'Building in the background; a card will appear when it is ready.' };
    });

    add({ name: 'use_computer', description: 'Use a real web browser. mode "research" can search and read but cannot submit/book/buy (blocked). mode "act" carries out an APPROVED plan (needs approval_id) on the approved site only, all the way through the final confirm/book/buy click (say so in the goal). Returns what it found or did.', parameters: { type: 'object', properties: { goal: { type: 'string', description: 'Concrete goal with all details (date, time, players, budget…)' }, start_url: { type: 'string' }, mode: { type: 'string', enum: ['research', 'act'] }, approval_id: { type: 'string' } }, required: ['goal', 'start_url', 'mode'] } }, async (a) => {
      if (!this.computer) return { error: 'No computer is available on this server.' };
      let host;
      try { host = new URL(a.start_url).host; } catch { return { error: 'start_url must be a full URL' }; }
      const s = this.settings();
      if (s.allowedHosts.length && !s.allowedHosts.includes(host.toLowerCase())) return { error: `${host} is not in this group's allowed sites` };
      let actHost = null, plan = '', approvedBy = '';
      if (a.mode === 'act') {
        const ap = this.meta.approvals?.[a.approval_id];
        if (!ap || ap.status !== 'approved') return { error: 'Act mode needs an approved approval_id. Use request_approval first.' };
        if (Date.now() - ap.createdAt > APPROVAL_TTL_MS) return { error: 'That approval expired.' };
        if (ap.used) return { error: 'That approval was already used.' };
        actHost = ap.site;
        plan = ap.plan;
        approvedBy = this.engine.member(ap.decidedBy)?.name || '';
        ap.used = true;
        e.saveMeta();
      }
      const card = e.agentMessage(ctx.spaceId, '', { card: { type: 'computer', title: `${a.mode === 'act' ? 'Booking on' : 'Browsing'} ${host}`, lines: [], status: 'running', site: host } });
      this.#setBusy(ctx.spaceId, `${a.mode === 'act' ? 'working on' : 'browsing'} ${host}…`);
      const lines = [];
      const secretInfo = this.listSecrets();
      let result;
      try {
      result = await runComputer({
        llm: this.llm, driver: this.computer, goal: a.goal, startUrl: a.start_url, mode: a.mode, actHost, plan, approvedBy,
        secrets: await this.#openSecrets(), secretInfo, allowPrivateHosts: this.allowPrivateHosts, log: this.log,
        onStep: async ({ line, screenshot }) => {
          lines.push(line);
          let image;
          if (screenshot) image = await this.saveMedia(screenshot, 'image/jpeg').catch(() => null);
          e.patchMessage(ctx.spaceId, card.id, { card: { type: 'computer', title: `${a.mode === 'act' ? 'Booking on' : 'Browsing'} ${host}`, lines: lines.slice(-6), status: 'running', site: host, ...(image ? { image } : {}) } }, { quiet: true });
        },
      });
      } catch (err) {
        this.log.warn?.(`computer failed: ${err.message}`);
        result = { ok: false, result: `The browser hit a problem: ${err.message.split('\n')[0].slice(0, 140)}`, url: '', usedSecrets: [] };
        lines.push('The browser hit a problem');
        if (a.mode === 'act' && this.meta.approvals?.[a.approval_id]) { this.meta.approvals[a.approval_id].used = false; e.saveMeta(); }
      }
      // An approved run that never submitted anything (or failed) leaves the approval usable.
      const retry = a.mode === 'act' && (!result.ok || !result.submitted) && this.meta.approvals?.[a.approval_id];
      if (retry) { this.meta.approvals[a.approval_id].used = false; e.saveMeta(); }
      const last = e.findMessage(ctx.spaceId, card.id);
      e.patchMessage(ctx.spaceId, card.id, { card: { ...last.card, status: result.ok ? 'done' : 'failed', lines: lines.slice(-6) } });
      for (const n of result.usedSecrets || []) step('vault', `used ${n} on ${host}`);
      step(`computer (${a.mode})`, `${host}: ${result.result.slice(0, 100)}`, result.ok);
      this.#setBusy(ctx.spaceId, 'thinking…');
      return { ok: result.ok, result: result.result, final_url: result.url, ...(a.mode === 'act' ? { submitted: !!result.submitted, ...(retry ? { note: `Nothing was submitted, so approval ${a.approval_id} is still valid: call use_computer again in act mode with it to finish the plan.` } : {}) } : {}) };
    });

    add({ name: 'request_approval', description: 'Ask the group to approve something with real-world consequences. Posts an Approve/Decline card. Then stop and tell the group you are waiting.', parameters: { type: 'object', properties: { title: { type: 'string', description: 'e.g. "Book Moore Park, Sat 7:12am for 3"' }, details: { type: 'array', items: { type: 'string' }, description: 'Short lines: time, players, cost, who it is booked under' }, site: { type: 'string', description: 'Host the action happens on, e.g. moorepark.example' }, plan: { type: 'string', description: 'Exactly what you will do once approved' } }, required: ['title', 'site', 'plan'] } }, async (a) => {
      const id = rid('ap');
      let site = String(a.site || '').trim().toLowerCase();
      try { if (site.includes('/')) site = new URL(site.startsWith('http') ? site : `https://${site}`).host; } catch { /* keep */ }
      const msg = e.agentMessage(ctx.spaceId, '', {
        card: { type: 'approval', title: cleanText(a.title, 120), lines: (Array.isArray(a.details) ? a.details : []).map((x) => cleanText(x, 120)).slice(0, 6), status: 'pending', site },
        buttons: [{ id: 'approve', label: 'Approve', style: 'primary' }, { id: 'decline', label: 'Decline', style: 'default' }],
      });
      (this.meta.approvals ||= {})[id] = { id, spaceId: ctx.spaceId, messageId: msg.id, title: a.title, plan: cleanText(a.plan, 800), site, requestedBy: ctx.user.id, status: 'pending', createdAt: Date.now() };
      e.saveMeta();
      ctx.awaiting = true;
      step('request_approval', `${a.title} @ ${site}`);
      return { ok: true, approval_id: id, status: 'pending — a member must tap Approve; stop here and say so briefly' };
    });

    add({ name: 'schedule_task', description: 'Schedule something you will do later, once or repeatedly (e.g. every Thursday 6pm check tee times and post the best three). The instruction is what you will be told when it runs.', parameters: { type: 'object', properties: { instruction: { type: 'string' }, every: { type: 'string', enum: ['once', 'hour', 'day', 'week'] }, weekday: { type: 'integer', minimum: 0, maximum: 6, description: '0 = Sunday' }, hour: { type: 'integer', minimum: 0, maximum: 23 }, minute: { type: 'integer', minimum: 0, maximum: 59 }, at_epoch_ms: { type: 'number', description: 'for once' } }, required: ['instruction', 'every'] } }, async (a) => {
      const task = { id: rid('t'), spaceId: ctx.spaceId, prompt: cleanText(a.instruction, 600), schedule: { every: a.every, weekday: a.weekday, hour: a.hour, minute: a.minute, at: a.at_epoch_ms }, createdBy: ctx.user.id, createdAt: Date.now(), lastRun: null, next: null };
      this.#scheduleTask(task);
      if (!task.next) return { error: 'That time is in the past' };
      (this.meta.agentTasks ||= []).push(task);
      e.saveMeta();
      const when = new Date(task.next).toLocaleString('en-AU', { timeZone: this.meta.group.tz, weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });
      e.agentMessage(ctx.spaceId, '', { card: { type: 'task', title: `⏰ ${task.prompt.slice(0, 80)}`, lines: [`${a.every === 'once' ? 'Once' : `Every ${a.every}`} · next ${when}`], status: 'pending' } });
      step('schedule_task', `${task.prompt} (${a.every})`);
      return { ok: true, task_id: task.id, next: when };
    });

    add({ name: 'list_tasks', description: 'List scheduled tasks.', parameters: { type: 'object', properties: {} } }, async () => ({ tasks: this.listTasks() }));
    add({ name: 'cancel_task', description: 'Cancel a scheduled task.', parameters: { type: 'object', properties: { task_id: { type: 'string' } }, required: ['task_id'] } }, async (a) => { step('cancel_task', a.task_id); return this.cancelTask(a.task_id); });
    add({ name: 'remember', description: 'Remember a durable fact or preference about the group (e.g. "Mick plays off 18", "Usual course: Moore Park").', parameters: { type: 'object', properties: { note: { type: 'string' } }, required: ['note'] } }, async (a) => {
      const s = this.settings();
      s.memory.push(cleanText(a.note, 160));
      if (s.memory.length > 40) s.memory.shift();
      e.saveMeta();
      step('remember', a.note);
      return { ok: true };
    });
    return { tools, handlers };
  }
}
