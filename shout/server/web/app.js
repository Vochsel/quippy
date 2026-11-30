// Shout web client. Same screens as the native apps (docs/DESIGN.md), in plain
// JS: Today, the group lounge with its rail, spaces (pinned page + chat sheet),
// action forms built from JSON Schema, private AI whispers and the app builder.

// ---------- tiny helpers ----------
const h = (tag, attrs, ...kids) => {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'class') el.className = v;
    else if (k === 'style') el.setAttribute('style', v);
    else if (k === 'value') el.value = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  for (const kid of kids.flat()) if (kid != null && kid !== false) el.append(kid.nodeType ? kid : String(kid));
  return el;
};
const $ = (sel) => document.querySelector(sel);
const store = {
  get(k) { try { return localStorage.getItem(k); } catch { return null; } },
  set(k, v) { try { if (v == null) localStorage.removeItem(k); else localStorage.setItem(k, v); } catch { /* private mode */ } },
};
function toast(msg) {
  const t = $('#toast');
  t.textContent = msg; t.classList.add('show');
  clearTimeout(toast.t); toast.t = setTimeout(() => t.classList.remove('show'), 2200);
}
const dark = () => matchMedia('(prefers-color-scheme: dark)').matches;
const initial = (n) => (n || '?').trim().slice(0, 1).toUpperCase();
function avatar(m, cls = '') { return h('div', { class: `av ${cls}`, style: `background:${m?.color || '#9A8F84'}` }, initial(m?.name)); }
function rel(ms) {
  const d = ms - Date.now(), a = Math.abs(d);
  const f = new Intl.RelativeTimeFormat(undefined, { numeric: 'auto' });
  if (a < 60000) return d < 0 ? 'just now' : 'now';
  if (a < 3600000) return f.format(Math.round(d / 60000), 'minute');
  if (a < 86400000) return f.format(Math.round(d / 3600000), 'hour');
  return f.format(Math.round(d / 86400000), 'day');
}
function dayLabel(ms) {
  const d = new Date(ms), t = new Date();
  const y = new Date(); y.setDate(t.getDate() - 1);
  if (d.toDateString() === t.toDateString()) return 'Today';
  if (d.toDateString() === y.toDateString()) return 'Yesterday';
  return d.toLocaleDateString([], { weekday: 'short', day: 'numeric', month: 'short' });
}

// ---------- state ----------
const S = {
  token: store.get('shout.token'),
  user: JSON.parse(store.get('shout.user') || 'null'),
  home: null,
  live: null,
  ui: { asking: {}, drafts: {}, whisper: null, sheet: 'peek', frames: {}, slash: null, pulse: new Set() },
};

async function api(method, path, body, { raw, type } = {}) {
  const res = await fetch(path, {
    method,
    headers: { ...(S.token ? { authorization: `Bearer ${S.token}` } : {}), ...(raw ? { 'content-type': type } : body !== undefined ? { 'content-type': 'application/json' } : {}) },
    body: raw ?? (body !== undefined ? JSON.stringify(body) : undefined),
  });
  const data = await res.json().catch(() => ({}));
  if (res.status === 401 && S.token) { signOut(); throw new Error('Signed out'); }
  if (!res.ok) throw new Error(data.error || `Error ${res.status}`);
  return data;
}

function signOut() {
  S.token = null; S.user = null;
  store.set('shout.token', null); store.set('shout.user', null);
  S.live?.close(); S.live = null;
  location.hash = '#/';
  route();
}

// ---------- live group connection ----------
class Live {
  constructor(gid) {
    this.gid = gid; this.snap = null; this.messages = {}; this.states = {}; this.typing = {}; this.pending = {}; this.n = 0;
    this.backoff = 1000; this.closed = false; this.connect();
  }
  connect() {
    const ws = this.ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws?group=${this.gid}&token=${encodeURIComponent(S.token)}`);
    ws.onopen = () => { this.backoff = 1000; };
    ws.onmessage = (ev) => this.onMsg(JSON.parse(ev.data));
    ws.onclose = () => {
      for (const k in this.pending) { this.pending[k].reject(new Error('Connection lost')); delete this.pending[k]; }
      if (!this.closed) { setTimeout(() => this.connect(), this.backoff); this.backoff = Math.min(this.backoff * 2, 30000); }
    };
    clearInterval(this.ping);
    this.ping = setInterval(() => { if (ws.readyState === 1) ws.send('{"t":"ping"}'); }, 25000);
  }
  close() { this.closed = true; clearInterval(this.ping); this.ws?.close(); }
  call(msg) {
    return new Promise((resolve, reject) => {
      if (this.ws.readyState !== 1) return reject(new Error('Not connected — try again'));
      const clientId = `c${++this.n}`;
      this.pending[clientId] = { resolve, reject };
      this.ws.send(JSON.stringify({ ...msg, clientId }));
    });
  }
  space(id) { return this.snap?.spaces.find((s) => s.id === id); }
  member(id) {
    if (id === 'agent') return { id, name: this.snap?.agent?.name || 'Shout', color: '#FF5A1F' };
    return this.snap?.members.find((m) => m.id === id) || { id, name: 'Someone', color: '#9A8F84' };
  }
  agentName() { return this.snap?.agent?.name || 'Shout'; }
  lounge() { return this.snap?.spaces.find((s) => s.kind === 'lounge'); }
  onMsg(m) {
    switch (m.t) {
      case 'snapshot':
        this.snap = m;
        for (const [sid, list] of Object.entries(m.messages)) {
          const byId = new Map((this.messages[sid] || []).map((x) => [x.id, x]));
          for (const x of list) byId.set(x.id, x);
          this.messages[sid] = [...byId.values()].sort((a, b) => a.seq - b.seq);
        }
        this.states = { ...m.states };
        return mountRoute();
      case 'message': {
        const list = this.messages[m.message.spaceId] ||= [];
        const i = list.findIndex((x) => x.id === m.message.id);
        if (i >= 0) list[i] = m.message; else { list.push(m.message); delete this.typing[m.message.spaceId]; }
        return refresh();
      }
      case 'state': {
        const prev = this.states[m.spaceId];
        this.states[m.spaceId] = m.state;
        if (prev && prev.summary !== m.state.summary) S.ui.pulse.add(m.spaceId);
        return refresh();
      }
      case 'space': {
        const i = this.snap.spaces.findIndex((s) => s.id === m.space.id);
        const old = i >= 0 ? this.snap.spaces[i] : null;
        if (i >= 0) this.snap.spaces[i] = m.space; else this.snap.spaces.push(m.space);
        this.messages[m.space.id] ||= [];
        if (old && old.app?.version !== m.space.app?.version) delete S.ui.frames[m.space.id];
        return mountRoute();
      }
      case 'members': this.snap.members = m.members; return refresh();
      case 'agent': this.snap.agent = m.agent; return refresh();
      case 'presence': this.snap.online = m.online; return refresh();
      case 'group': this.snap.group = m.group; return refresh();
      case 'typing':
        this.typing[m.spaceId] = { userId: m.userId, at: Date.now() };
        refresh();
        setTimeout(refresh, 4000);
        return;
      case 'ack': {
        const p = this.pending[m.clientId];
        if (!p) return;
        delete this.pending[m.clientId];
        return m.ok ? p.resolve(m.result) : p.reject(new Error(m.error));
      }
      default:
    }
  }
}

// ---------- routing ----------
function parseRoute() {
  const p = location.hash.replace(/^#\/?/, '').split('/').filter(Boolean);
  if (p[0] === 'join' && p[1]) return { name: 'join', code: p[1] };
  if (p[0] === 'g' && p[1] && p[2] === 's' && p[3]) return { name: 'space', gid: p[1], sid: p[3] };
  if (p[0] === 'g' && p[1]) return { name: 'group', gid: p[1] };
  return { name: 'today' };
}
const go = (hash) => { location.hash = hash; };
window.addEventListener('hashchange', route);
window.addEventListener('message', (e) => {
  if (e.origin !== location.origin || !e.data?.shout) return;
  if (e.data.shout.type === 'openChat') { S.ui.sheet = 'half'; refresh(); }
  if (e.data.shout.type === 'haptic' && navigator.vibrate) navigator.vibrate(e.data.shout.style === 'error' ? [20, 40, 20] : 12);
});

function route() {
  closeModal();
  const r = parseRoute();
  if (!S.token) return mount(welcomeView(r.name === 'join' ? r.code : null));
  if (r.name === 'join') return joinByCode(r.code);
  if (r.name === 'today') {
    if (S.live) { S.live.close(); S.live = null; }
    mount(todayView());
    return loadHome();
  }
  if (!S.live || S.live.gid !== r.gid) {
    S.live?.close();
    S.live = new Live(r.gid);
    S.ui.frames = {};
    return mount(h('div', { class: 'screen center', style: 'justify-content:center' }, h('div', { class: 'muted' }, 'Loading…')));
  }
  mountRoute();
}

function mount(el) { $('#root').replaceChildren(el); }

// ---------- welcome / onboarding ----------
function welcomeView(code) {
  const name = h('input', { placeholder: 'What do your mates call you?', maxlength: 40, autofocus: true });
  const go1 = async () => {
    if (!name.value.trim()) return name.focus();
    try {
      const r = await api('POST', '/api/auth/register', { name: name.value.trim() });
      S.token = r.token; S.user = r.user;
      store.set('shout.token', r.token); store.set('shout.user', JSON.stringify(r.user));
      if (code) return joinByCode(code);
      route();
      openGroupSheet();
    } catch (e) { toast(e.message); }
  };
  name.addEventListener('keydown', (e) => e.key === 'Enter' && go1());
  return h('div', { class: 'screen pad', style: 'justify-content:center;gap:28px' },
    h('div', {}, h('div', { class: 'wordmark' }, 'Shout'), h('p', { class: 'muted', style: 'font-size:19px;margin:10px 0 0' }, 'Your groups, with a little AI that builds you things.')),
    h('div', { class: 'stack' }, name, h('button', { class: 'btn', onclick: go1 }, code ? 'Join the group' : "Let's go")),
    h('p', { class: 'muted small center' }, 'No password. This browser remembers you.'));
}

async function joinByCode(code) {
  try {
    const r = await api('POST', '/api/groups/join', { code });
    toast(`You're in ${r.group.emoji} ${r.group.name}`);
    go(`#/g/${r.group.id}`);
  } catch (e) { toast(e.message); go('#/'); }
}

function openGroupSheet(tab = 'create') {
  let mode = tab;
  const body = h('div');
  const draw = () => {
    const seg = h('div', { class: 'seg', style: 'margin-bottom:18px' },
      h('button', { class: mode === 'create' ? 'on' : '', onclick: () => { mode = 'create'; draw(); } }, 'Create a group'),
      h('button', { class: mode === 'join' ? 'on' : '', onclick: () => { mode = 'join'; draw(); } }, 'Join with a code'));
    if (mode === 'join') {
      const code = h('input', { placeholder: 'ABC123', maxlength: 6, style: 'text-transform:uppercase;font-size:24px;letter-spacing:.2em;text-align:center;font-weight:800' });
      body.replaceChildren(seg, h('div', { class: 'field' }, code), h('button', { class: 'btn', onclick: () => code.value.trim() && joinByCode(code.value.trim()) }, 'Join'));
      return;
    }
    const name = h('input', { placeholder: 'The Boys', maxlength: 40 });
    const emoji = h('input', { placeholder: '🍻', maxlength: 4, style: 'width:72px;text-align:center;font-size:22px' });
    const starters = new Set();
    const tog = (id, label) => h('button', { class: 'tpl', onclick: (e) => { starters.has(id) ? starters.delete(id) : starters.add(id); e.currentTarget.style.borderColor = starters.has(id) ? 'var(--accent)' : ''; e.currentTarget.style.background = starters.has(id) ? 'color-mix(in srgb,var(--accent) 10%,var(--surface))' : ''; } }, h('span', { class: 'e' }, label[0]), label[1]);
    body.replaceChildren(seg,
      h('div', { class: 'field' }, h('label', {}, 'Name'), h('div', { class: 'row' }, emoji, name)),
      h('div', { class: 'field' }, h('label', {}, 'Start with'), h('div', { class: 'templates', style: 'grid-template-columns:1fr 1fr' }, tog('golf', ['⛳', 'Golf']), tog('weekly-video', ['🎥', 'Weekly video']))),
      h('button', { class: 'btn', onclick: async () => {
        if (!name.value.trim()) return name.focus();
        try {
          const r = await api('POST', '/api/groups', { name: name.value.trim(), emoji: emoji.value.trim() || '💬', starters: [...starters] });
          closeModal();
          go(`#/g/${r.group.id}`);
          setTimeout(() => inviteSheet(r.group), 600);
        } catch (e) { toast(e.message); }
      } }, 'Create'));
  };
  draw();
  openModal('Your groups', body);
}

// ---------- Today ----------
function todayView() {
  return h('div', { class: 'screen' },
    h('div', { class: 'topbar' }, h('h1', { class: 'large-title' }, 'Today'),
      h('div', { class: 'row' }, h('button', { class: 'icon-btn', title: 'New or join group', onclick: () => openGroupSheet() }, '＋'),
        h('button', { onclick: settingsSheet, title: 'Profile' }, avatar(S.user)))),
    h('div', { id: 'today-body' }, h('div', { class: 'pad muted' }, 'Loading…')));
}

async function loadHome() {
  try {
    S.home = await api('GET', '/api/home');
    const me = await api('GET', '/api/me');
    S.user = me.user; store.set('shout.user', JSON.stringify(me.user));
  } catch (e) { return toast(e.message); }
  const el = $('#today-body');
  if (!el) return;
  const { attention, groups } = S.home;
  el.replaceChildren(
    h('div', { class: 'section-h', style: 'margin-left:20px' }, 'Up to you'),
    attention.length ? h('div', { class: 'attention' }, attention.map((a) => h('div', { class: 'att', onclick: (e) => { if (!e.target.closest('button')) go(`#/g/${a.groupId}/s/${a.spaceId}`); } },
      h('div', { class: 'row' }, h('div', { class: 'em' }, a.spaceEmoji || '•'), h('div', { class: 'grow' }, h('div', { class: 'small muted ellipsis' }, `${a.groupName} · ${a.spaceName}`), a.due ? h('div', { class: 'small muted' }, rel(a.due)) : null)),
      h('div', { class: 'txt' }, a.text),
      a.actions.length ? h('div', { class: 'acts' }, a.actions.map((x, i) => h('button', { class: `btn ${i ? 'ghost' : ''}`, onclick: async () => {
        try { await api('POST', `/api/groups/${a.groupId}/spaces/${a.spaceId}/act`, { action: x.name, params: x.params }); toast('Done ✓'); loadHome(); } catch (e) { toast(e.message); }
      } }, x.label))) : null)))
      : h('div', { class: 'empty-calm' }, "Nothing's on you. Nice."),
    h('div', { class: 'section-h', style: 'margin-left:20px' }, 'Groups'),
    h('div', { class: 'pad' },
      groups.length ? groups.map((g) => h('button', { class: 'card gcard', onclick: () => go(`#/g/${g.id}`) },
        h('div', { class: 'row between' }, h('div', { class: 'row grow' }, h('span', { style: 'font-size:26px' }, g.emoji), h('div', { class: 'grow' }, h('div', { class: 'gname ellipsis' }, g.name),
          h('div', { class: 'small muted ellipsis' }, g.lastMessage ? `${g.lastMessage.userName ? g.lastMessage.userName + ': ' : ''}${g.lastMessage.text}` : 'Say hi'))),
          h('div', { class: 'row' }, g.unread ? h('span', { class: 'badge' }, String(Math.min(g.unread, 99))) : null, h('div', { class: 'faces' }, g.members.slice(0, 4).map((m) => avatar(m))))),
        h('div', { class: 'minitiles' }, g.spaces.filter((s) => s.kind !== 'lounge').map((s) => h('div', { class: 'minitile ellipsis' }, `${s.emoji} ${s.summary || s.name}`)))))
        : h('div', { class: 'card center stack' }, h('div', { style: 'font-size:40px' }, '👋'), h('div', {}, 'Make a group for your crew, or join one with a code.'), h('button', { class: 'btn', onclick: () => openGroupSheet() }, 'Get started'))));
}

// ---------- group & space screens ----------
function mountRoute() {
  const r = parseRoute();
  if (!S.live?.snap || (r.name !== 'group' && r.name !== 'space')) return;
  const L = S.live;
  if (r.name === 'space') {
    const sp = L.space(r.sid);
    if (!sp) return go(`#/g/${r.gid}`);
    if (sp.app) return mountSpace(sp);
  }
  const sid = r.name === 'space' ? r.sid : L.lounge().id;
  const sp = L.space(sid);
  const isLounge = sp.kind === 'lounge';
  mount(h('div', { class: 'screen', 'data-screen': 'chat' },
    h('div', { class: 'navbar' },
      h('button', { class: 'icon-btn', onclick: () => go(isLounge ? '#/' : `#/g/${L.gid}`) }, '‹'),
      h('button', { class: 'grow', style: 'text-align:left', onclick: () => isLounge ? groupInfoSheet() : spaceMenu(sp) },
        h('div', { class: 'nt ellipsis' }, isLounge ? `${L.snap.group.emoji} ${L.snap.group.name}` : `${sp.emoji} ${sp.name}`),
        h('div', { class: 'small muted', id: 'nav-sub' }, '')),
      isLounge ? h('button', { class: 'icon-btn', onclick: groupInfoSheet, title: 'Invite' }, '👥') : null),
    isLounge ? h('div', { class: 'rail', id: 'rail' }) : null,
    h('div', { class: 'chat', id: 'msgs' }),
    composerView(sid)));
  refresh(true);
}

function mountSpace(sp) {
  const L = S.live;
  const existing = document.querySelector(`.space[data-sid="${sp.id}"]`);
  if (existing) {
    if (S.ui.frames[sp.id] !== sp.app?.version) loadFrame(sp);
    return refresh();
  }
  S.ui.sheet = 'peek';
  const frame = h('div', { class: 'frame', id: 'frame' });
  mount(h('div', { class: 'space', 'data-sid': sp.id },
    h('div', { class: 'navbar' },
      h('button', { class: 'icon-btn', onclick: () => go(`#/g/${L.gid}`) }, '‹'),
      h('button', { class: 'grow', style: 'text-align:left', onclick: () => spaceMenu(sp) },
        h('div', { class: 'nt ellipsis' }, `${sp.emoji} ${sp.name}`), h('div', { class: 'small muted', id: 'nav-sub' }, L.states[sp.id]?.summary || '')),
      h('button', { class: 'icon-btn', onclick: () => spaceMenu(sp) }, '⋯')),
    frame,
    h('div', { class: `sheet ${S.ui.sheet}`, id: 'sheet' },
      h('button', { class: 'grab', onclick: () => { S.ui.sheet = S.ui.sheet === 'peek' ? 'half' : S.ui.sheet === 'half' ? 'full' : 'peek'; refresh(); } }, h('span')),
      h('div', { class: 'last ellipsis', id: 'last' }),
      h('div', { class: 'msgs' }, h('div', { class: 'chat', id: 'msgs' })),
      composerView(sp.id))));
  loadFrame(sp);
  refresh(true);
}

async function loadFrame(sp) {
  const frame = $('#frame');
  if (!frame) return;
  try {
    const v = await api('POST', `/api/groups/${S.live.gid}/spaces/${sp.id}/view`, { theme: dark() ? 'dark' : 'light', inset: 156 });
    const f = h('iframe', { src: v.url, title: sp.name, allow: 'camera; microphone; autoplay; fullscreen' });
    frame.replaceChildren(f);
    S.ui.frames[sp.id] = sp.app?.version;
  } catch (e) { frame.replaceChildren(h('div', { class: 'pad muted', style: 'padding-top:40px' }, e.message)); }
}

function refresh(scrollBottom = false) {
  const L = S.live;
  if (!L?.snap) return;
  const r = parseRoute();
  if (r.name !== 'group' && r.name !== 'space') return;
  const sid = r.name === 'space' ? r.sid : L.lounge().id;
  const sp = L.space(sid);
  if (!sp) return;
  // rail
  const rail = $('#rail');
  if (rail) {
    rail.replaceChildren(...L.snap.spaces.filter((s) => s.kind !== 'lounge' && !s.archived).map((s) => {
      const list = L.messages[s.id] || [];
      const unread = list.length && list[list.length - 1].seq > (L.snap.reads?.[s.id] || 0) && list[list.length - 1].kind !== 'event';
      const t = h('button', { class: `tile ${S.ui.pulse.has(s.id) ? 'pulse' : ''}`, onclick: () => go(`#/g/${L.gid}/s/${s.id}`) },
        h('div', { class: 'te' }, s.emoji), h('div', { class: 'tn ellipsis' }, s.name), h('div', { class: 'ts' }, L.states[s.id]?.summary || (s.app ? '' : 'Chat')),
        unread ? h('span', { class: 'dot' }) : null);
      return t;
    }), h('button', { class: 'tile new', onclick: () => builderSheet() }, '＋ New space'));
    S.ui.pulse.clear();
  }
  const sub = $('#nav-sub');
  if (sub) {
    const online = (L.snap.online || []).filter((id) => id !== L.snap.me.id).length;
    sub.textContent = sp.app ? (L.states[sid]?.summary || '') : `${L.snap.members.length} members${online ? ` · ${online} here` : ''}`;
  }
  // sheet
  const sheet = $('#sheet');
  if (sheet) sheet.className = `sheet ${S.ui.sheet}`;
  const last = $('#last');
  if (last) {
    const m = [...(L.messages[sid] || [])].reverse().find((x) => x.kind !== 'event');
    last.textContent = m ? `${m.userId ? L.member(m.userId).name : 'Shout'}: ${m.text || (m.media ? `sent a ${m.media.type}` : '')}` : 'No messages yet — say something';
  }
  // messages
  const box = $('#msgs');
  if (box) {
    const scroller = sheet ? box.parentElement : document.scrollingElement;
    const atBottom = scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight < 120;
    box.replaceChildren(...messageViews(sid));
    const t = L.typing[sid];
    const busy = L.snap.agent?.busy;
    box.append(h('div', { class: 'typing' }, busy && busy.spaceId === sid ? h('span', { class: 'agent-busy' }, `✦ ${L.agentName()} is ${busy.text}`) : t && Date.now() - t.at < 4000 ? `${L.member(t.userId).name} is typing…` : ''));
    if (scrollBottom || atBottom) requestAnimationFrame(() => { scroller.scrollTop = scroller.scrollHeight; });
    const list = L.messages[sid] || [];
    if (list.length) {
      const seq = list[list.length - 1].seq;
      if ((L.snap.reads[sid] || 0) < seq) { L.snap.reads[sid] = seq; L.ws.readyState === 1 && L.ws.send(JSON.stringify({ t: 'read', spaceId: sid, seq })); }
    }
  }
  // chips + whisper
  const chips = $('#chips');
  if (chips) chips.replaceChildren(...chipViews(sid));
  const w = $('#whisper');
  if (w) w.replaceChildren(...whisperView(sid));
}

function messageViews(sid) {
  const L = S.live;
  const list = L.messages[sid] || [];
  const out = [];
  if (list.length && list[0].seq > 1) out.push(h('button', { class: 'event tap', onclick: () => loadOlder(sid) }, 'Load earlier messages'));
  let lastDay = null, run = null;
  for (const m of list) {
    const day = dayLabel(m.createdAt);
    if (day !== lastDay) { out.push(h('div', { class: 'day' }, day)); lastDay = day; run = null; }
    if (m.kind === 'event') {
      out.push(h('div', { class: `event ${m.ref ? 'tap' : ''}`, onclick: m.ref ? () => go(`#/g/${L.gid}/s/${m.ref}`) : null }, m.text));
      run = null; continue;
    }
    if (m.kind === 'agent') {
      out.push(agentRow(m, sid));
      run = null; continue;
    }
    if (m.kind === 'ai') {
      out.push(h('div', { class: 'ai' }, h('div', {}, h('div', { class: 'lab' }, '✦ Shout'), h('div', { style: 'white-space:pre-wrap' }, m.text), h('div', { class: 'small muted', style: 'margin-top:4px' }, `shared by ${L.member(m.sharedBy).name}`))));
      run = null; continue;
    }
    const mine = m.userId === L.snap.me.id;
    const body = m.kind === 'media'
      ? h('div', { class: 'bubble media' }, m.media.type === 'video' ? h('video', { src: m.media.url, controls: true, playsinline: true, preload: 'metadata' }) : h('img', { src: m.media.url, alt: '', loading: 'lazy' }), m.text ? h('div', { style: 'padding:6px 9px 4px' }, m.text) : null)
      : h('div', { class: 'bubble' }, m.text);
    body.addEventListener('contextmenu', (e) => { e.preventDefault(); reactionPicker(sid, m.id); });
    attachLongPress(body, () => reactionPicker(sid, m.id));
    const reacts = reactionsView(sid, m);
    if (run && run.userId === m.userId && m.createdAt - run.at < 5 * 60000) {
      run.col.append(body); if (reacts) run.col.append(reacts); run.at = m.createdAt; continue;
    }
    const member = L.member(m.userId);
    const col = h('div', { class: 'col' }, !mine ? h('div', { class: 'who', style: `color:${member.color}` }, member.name) : null, body, reacts);
    out.push(h('div', { class: `run ${mine ? 'mine' : ''}` }, !mine ? avatar(member, 'sm') : null, col));
    run = { userId: m.userId, at: m.createdAt, col };
  }
  return out;
}

const REACTION_SET = ['👍', '❤️', '😂', '🔥', '⛳', '👏', '🎉'];

function reactionsView(sid, m) {
  const entries = Object.entries(m.reactions || {}).filter(([, ids]) => ids.length);
  if (!entries.length) return null;
  const me = S.live.snap.me.id;
  return h('div', { class: 'reacts' }, entries.map(([emoji, ids]) => h('button', {
    class: `react ${ids.includes(me) ? 'mine' : ''}`, title: ids.map((id) => S.live.member(id).name).join(', '),
    onclick: () => S.live.call({ t: 'react', spaceId: sid, messageId: m.id, emoji }).catch((e) => toast(e.message)),
  }, `${emoji} ${ids.length}`)));
}

function reactionPicker(sid, mid) {
  openModal('React', h('div', { class: 'picker' }, REACTION_SET.map((e) => h('button', { onclick: () => { closeModal(); S.live.call({ t: 'react', spaceId: sid, messageId: mid, emoji: e }).catch((err) => toast(err.message)); } }, e))));
}

function attachLongPress(el, fn) {
  let t = null;
  el.addEventListener('touchstart', () => { t = setTimeout(fn, 520); }, { passive: true });
  ['touchend', 'touchmove', 'touchcancel'].forEach((ev) => el.addEventListener(ev, () => clearTimeout(t), { passive: true }));
}

const STATUS = { pending: 'Waiting', approved: 'Approved', declined: 'Declined', expired: 'Expired', running: 'Working', done: 'Done', failed: 'Failed' };

function agentRow(m, sid) {
  const L = S.live;
  const card = m.card;
  const inner = h('div', { class: 'agent-bubble' });
  if (m.text) inner.append(h('div', { class: 'agent-text' }, m.text));
  if (card) {
    const by = card.by ? ` by ${L.member(card.by).name}` : '';
    inner.append(h('div', { class: `card-in ${card.type}` },
      h('div', { class: 'row between' }, h('div', { class: 'card-title' }, card.type === 'computer' ? `🖥️ ${card.title}` : card.title),
        card.status ? h('span', { class: `pill st-${card.type === 'task' ? 'done' : card.status}` }, card.status === 'running' ? h('span', { class: 'spin' }) : null, card.type === 'task' ? 'Scheduled' : `${STATUS[card.status] || card.status}${['approved', 'declined', 'done'].includes(card.status) ? by : ''}`) : null),
      card.site && card.type === 'approval' ? h('div', { class: 'card-site' }, `🔒 Will act on ${card.site}`) : null,
      (card.lines || []).length ? h('div', { class: 'card-lines' }, card.lines.map((l) => h('div', {}, l))) : null,
      card.image ? h('img', { class: 'card-img', src: card.image, alt: 'Screenshot', onclick: () => openModal(card.title, h('img', { src: card.image, style: 'width:100%;border-radius:14px' })) }) : null));
  }
  const active = !card || !card.status || card.status === 'pending';
  if (m.buttons?.length) {
    inner.append(h('div', { class: 'agent-buttons' }, m.buttons.map((b) => h('button', {
      class: `btn small ${b.style === 'primary' ? '' : 'ghost'}`, disabled: !active,
      onclick: async (e) => { e.currentTarget.disabled = true; try { await L.call({ t: 'press', spaceId: sid, messageId: m.id, buttonId: b.id }); } catch (err) { toast(err.message); e.currentTarget.disabled = false; } },
    }, b.label))));
  }
  inner.addEventListener('contextmenu', (e) => { e.preventDefault(); reactionPicker(sid, m.id); });
  attachLongPress(inner, () => reactionPicker(sid, m.id));
  const a = L.snap.agent || { name: 'Shout', emoji: '✦' };
  return h('div', { class: 'run agent-run' }, h('div', { class: 'av sm agent-av' }, a.emoji || '✦'),
    h('div', { class: 'col' }, h('div', { class: 'who agent-who' }, a.name), inner, reactionsView(sid, m)));
}

async function loadOlder(sid) {
  const L = S.live;
  const list = L.messages[sid] || [];
  try {
    const r = await L.call({ t: 'history', spaceId: sid, before: list[0]?.seq });
    L.messages[sid] = [...r.messages, ...list];
    refresh();
  } catch (e) { toast(e.message); }
}

// ---------- composer, chips, slash, whisper ----------
function toolsFor(sid) {
  const L = S.live;
  const sp = L.space(sid);
  const from = sp.kind === 'lounge' ? L.snap.spaces.filter((s) => s.app && !s.archived) : sp.app ? [sp] : [];
  return from.flatMap((s) => s.app.tools.filter((t) => !t.system).map((t) => ({ space: s, tool: t })));
}

function chipViews(sid) {
  const sp = S.live.space(sid);
  if (!sp.app) return [];
  const tools = sp.app.tools.filter((t) => !t.system);
  const chips = tools.filter((t) => t.chip);
  return (chips.length ? chips : tools.slice(0, 3)).map((t) => h('button', { class: 'chip', onclick: () => runTool(sp, t) }, t.title));
}

function runTool(sp, tool) {
  const props = Object.keys(tool.params?.properties || {});
  if (!props.length) return doAct(sp.id, tool.name, {}).then((ok) => ok && toast('Done ✓'));
  actionForm(sp, tool);
}

async function doAct(sid, action, params) {
  try { await S.live.call({ t: 'act', spaceId: sid, action, params }); if (navigator.vibrate) navigator.vibrate(10); return true; }
  catch (e) { toast(e.message); return false; }
}

function composerView(sid) {
  const asking = () => !!S.ui.asking[sid];
  const ta = h('textarea', { rows: 1, placeholder: asking() ? 'Ask Shout privately…' : 'Message', value: S.ui.drafts[sid] || '' });
  const wrap = h('div', { class: 'composer-wrap', style: 'position:relative' });
  const comp = h('div', { class: `composer ${asking() ? 'asking' : ''}` });
  const ask = h('button', { class: `cbtn ${asking() ? 'on' : ''}`, title: 'Ask Shout privately', onclick: () => { S.ui.asking[sid] = !asking(); ask.className = `cbtn ${asking() ? 'on' : ''}`; comp.className = `composer ${asking() ? 'asking' : ''}`; ta.placeholder = asking() ? 'Ask Shout privately…' : 'Message'; send.textContent = asking() ? 'Ask' : 'Send'; ta.focus(); } }, '✦');
  const file = h('input', { type: 'file', accept: 'image/*,video/*', style: 'display:none', onchange: () => sendMedia(sid, file) });
  const send = h('button', { class: 'send', onclick: () => submit() }, asking() ? 'Ask' : 'Send');
  const autosize = () => { ta.style.height = 'auto'; ta.style.height = `${Math.min(ta.scrollHeight, 120)}px`; };
  let typingAt = 0;
  ta.addEventListener('input', () => {
    S.ui.drafts[sid] = ta.value; autosize();
    const at = ta.value.slice(0, ta.selectionStart).match(/(^|\s)@(\w*)$/);
    if (ta.value.startsWith('/')) showSlash(sid, ta.value.slice(1), wrap, ta);
    else if (at) showMentions(sid, at[2], wrap, ta);
    else hideSlash();
    if (Date.now() - typingAt > 2500 && ta.value && !asking()) { typingAt = Date.now(); S.live.ws.readyState === 1 && S.live.ws.send(JSON.stringify({ t: 'typing', spaceId: sid })); }
  });
  ta.addEventListener('keydown', (e) => {
    if (S.ui.slash && ['ArrowDown', 'ArrowUp', 'Enter', 'Escape'].includes(e.key)) return slashKey(e);
    if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); submit(); }
  });
  ta.addEventListener('focus', () => { if (S.ui.sheet === 'peek' && $('#sheet')) { S.ui.sheet = 'half'; refresh(); } });
  async function submit() {
    const text = ta.value.trim();
    if (!text) return;
    if (text.startsWith('/')) return;
    ta.value = ''; S.ui.drafts[sid] = ''; autosize();
    if (asking()) return askShout(sid, text);
    try { await S.live.call({ t: 'send', spaceId: sid, text }); } catch (e) { toast(e.message); ta.value = text; }
  }
  comp.append(h('button', { class: 'cbtn', title: 'Photo or video', onclick: () => file.click() }, '＋'), ta, ask, send, file);
  wrap.append(h('div', { id: 'whisper' }), h('div', { class: 'chips', id: 'chips' }), comp);
  return wrap;
}

async function sendMedia(sid, input) {
  const f = input.files?.[0];
  input.value = '';
  if (!f) return;
  toast('Uploading…');
  try {
    const up = await api('POST', `/api/media?group=${S.live.gid}`, undefined, { raw: f, type: f.type });
    await S.live.call({ t: 'send', spaceId: sid, text: '', media: up });
  } catch (e) { toast(e.message); }
}

function showSlash(sid, q, wrap, ta) {
  const items = toolsFor(sid).filter(({ tool }) => !q || `${tool.name} ${tool.title}`.toLowerCase().includes(q.toLowerCase()));
  hideSlash();
  if (!items.length) return;
  S.ui.slash = { items, sel: 0, ta, sid };
  const box = h('div', { class: 'slash', id: 'slash' });
  let lastSpace = null;
  items.forEach((it, i) => {
    if (S.live.space(sid).kind === 'lounge' && it.space.id !== lastSpace) { box.append(h('div', { class: 'sh' }, `${it.space.emoji} ${it.space.name}`)); lastSpace = it.space.id; }
    box.append(h('button', { class: i === 0 ? 'sel' : '', onclick: () => pickSlash(i) }, h('div', { style: 'font-weight:700' }, `/${it.tool.name}`), h('div', { class: 'small muted' }, it.tool.title)));
  });
  wrap.append(box);
}
function hideSlash() { $('#slash')?.remove(); S.ui.slash = null; }

function showMentions(sid, q, wrap, ta) {
  hideSlash();
  const L = S.live;
  const people = [{ name: L.agentName(), agent: true }, ...L.snap.members.filter((m) => m.id !== L.snap.me.id)]
    .filter((p) => !q || p.name.toLowerCase().startsWith(q.toLowerCase()));
  if (!people.length) return;
  const box = h('div', { class: 'slash', id: 'slash' }, people.map((p) => h('button', { onclick: () => {
    const pos = ta.selectionStart;
    const before = ta.value.slice(0, pos).replace(/@(\w*)$/, `@${p.name.replace(/\s+/g, '')} `);
    ta.value = before + ta.value.slice(pos);
    S.ui.drafts[sid] = ta.value;
    hideSlash(); ta.focus();
  } }, h('div', { class: 'row' }, p.agent ? h('div', { class: 'av sm agent-av' }, L.snap.agent?.emoji || '✦') : avatar(p, 'sm'), h('div', {}, h('div', { style: 'font-weight:700' }, p.name), p.agent ? h('div', { class: 'small muted' }, 'Your group\'s agent: answers in the chat') : null)))));
  wrap.append(box);
}
function slashKey(e) {
  const s = S.ui.slash;
  e.preventDefault();
  if (e.key === 'Escape') return hideSlash();
  if (e.key === 'Enter') return pickSlash(s.sel);
  s.sel = (s.sel + (e.key === 'ArrowDown' ? 1 : -1) + s.items.length) % s.items.length;
  [...$('#slash').querySelectorAll('button')].forEach((b, i) => b.classList.toggle('sel', i === s.sel));
}
function pickSlash(i) {
  const s = S.ui.slash;
  const it = s.items[i];
  s.ta.value = ''; S.ui.drafts[s.sid] = '';
  hideSlash();
  runTool(it.space, it.tool);
}

async function askShout(sid, text) {
  S.ui.whisper = { sid, loading: true, q: text };
  refresh();
  try {
    const w = await S.live.call({ t: 'ask', spaceId: sid, text });
    S.ui.whisper = { sid, ...w };
  } catch (e) { S.ui.whisper = { sid, text: e.message, actions: [], error: true }; }
  refresh();
}

function whisperView(sid) {
  const w = S.ui.whisper;
  if (!w || w.sid !== sid) return [];
  if (w.loading) return [h('div', { class: 'whisper' }, h('div', {}, h('div', { class: 'lab' }, '✦ Only you can see this'), h('div', { class: 'shimmer', style: 'margin-top:6px' }, 'Shout is thinking…')))];
  return [h('div', { class: 'whisper' }, h('div', {},
    h('div', { class: 'lab' }, '✦ Only you can see this'),
    h('div', { style: 'margin-top:4px;white-space:pre-wrap' }, w.text),
    (w.actions || []).map((a) => {
      const tool = S.live.space(a.space || sid)?.app?.tools.find((t) => t.name === a.name);
      const detail = Object.entries(a.params || {}).filter(([k]) => k !== 'player').map(([k, v]) => `${k} ${v}`).join(' · ');
      return h('div', { class: 'small', style: `margin-top:4px;color:${a.ok ? 'var(--good)' : 'var(--bad)'}` }, `${a.ok ? '✓' : '✕'} ${tool?.title || a.name}${detail ? ` · ${detail}` : ''}${a.error ? ` — ${a.error}` : ''}`);
    }),
    h('div', { class: 'acts' },
      !w.error ? h('button', { class: 'btn small', onclick: async () => { try { await S.live.call({ t: 'share', whisperId: w.id }); S.ui.whisper = null; refresh(); } catch (e) { toast(e.message); } } }, 'Share to chat') : null,
      h('button', { class: 'btn small ghost', onclick: () => { S.ui.whisper = null; refresh(); } }, 'Dismiss'))))];
}

// ---------- action form from JSON Schema ----------
function actionForm(sp, tool) {
  const L = S.live;
  const props = tool.params?.properties || {};
  const required = new Set(tool.params?.required || []);
  const values = {};
  const body = h('div');
  if (tool.description) body.append(h('p', { class: 'muted', style: 'margin-top:0' }, tool.description));
  for (const [name, p] of Object.entries(props)) {
    const label = h('label', {}, `${p.title || name}${required.has(name) ? '' : ' (optional)'}`);
    let control;
    if (p.type === 'string' && p.enum) {
      values[name] = p.default ?? (required.has(name) ? p.enum[0] : undefined);
      const titles = p.enumTitles || p.enum;
      if (p.enum.length <= 4) {
        control = h('div', { class: 'seg' });
        const draw = () => control.replaceChildren(...p.enum.map((v, i) => h('button', { class: values[name] === v ? 'on' : '', onclick: () => { values[name] = v; draw(); } }, titles[i])));
        draw();
      } else control = h('select', { onchange: (e) => { values[name] = e.target.value; } }, p.enum.map((v, i) => h('option', { value: v, selected: values[name] === v }, titles[i])));
    } else if (p.type === 'integer' && p.enum) {
      values[name] = p.default ?? p.enum[0];
      const titles = p.enumTitles || p.enum;
      control = h('select', { onchange: (e) => { values[name] = Number(e.target.value); } }, p.enum.map((v, i) => h('option', { value: String(v), selected: values[name] === v }, String(titles[i]))));
    } else if (p.format === 'member' && p.type === 'string') {
      values[name] = p.default ?? L.snap.me.id;
      control = h('div', { class: 'mchips' });
      const draw = () => control.replaceChildren(...L.snap.members.map((m) => h('button', { class: `mchip ${values[name] === m.id ? 'on' : ''}`, onclick: () => { values[name] = m.id; draw(); } }, avatar(m, 'sm'), m.name)));
      draw();
    } else if (p.type === 'array' && p.items?.format === 'member') {
      values[name] = new Set(p.default || L.snap.members.map((m) => m.id));
      control = h('div', { class: 'mchips' });
      const draw = () => control.replaceChildren(...L.snap.members.map((m) => h('button', { class: `mchip ${values[name].has(m.id) ? 'on' : ''}`, onclick: () => { values[name].has(m.id) ? values[name].delete(m.id) : values[name].add(m.id); draw(); } }, avatar(m, 'sm'), m.name)));
      draw();
    } else if (p.type === 'array') {
      control = h('input', { placeholder: 'Comma separated, e.g. 4, 4, 3, 5', oninput: (e) => { values[name] = e.target.value.split(/[,\s]+/).filter(Boolean).map((x) => (p.items?.type === 'string' ? x : Number(x))); } });
    } else if (p.format === 'media-url') {
      const info = h('div', { class: 'small muted', style: 'margin-top:6px' });
      const input = h('input', { type: 'file', accept: 'image/*,video/*', onchange: async () => {
        const f = input.files?.[0]; if (!f) return;
        info.textContent = 'Uploading…';
        try { const up = await api('POST', `/api/media?group=${L.gid}`, undefined, { raw: f, type: f.type }); values[name] = up.url; info.textContent = '✓ Uploaded'; } catch (e) { info.textContent = e.message; }
      } });
      control = h('div', {}, input, info);
    } else if (p.format === 'date-time') {
      const d = new Date(Date.now() + 86400000); d.setMinutes(0, 0, 0);
      const local = new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
      values[name] = d.getTime();
      control = h('input', { type: 'datetime-local', value: local, onchange: (e) => { values[name] = new Date(e.target.value).getTime(); } });
    } else if ((p.type === 'integer' || p.type === 'number') && p.minimum !== undefined && p.maximum !== undefined && p.maximum - p.minimum <= 60) {
      values[name] = p.default ?? p.minimum;
      const v = h('div', { class: 'v' }, String(values[name]));
      const step = (d) => { values[name] = Math.min(p.maximum, Math.max(p.minimum, values[name] + d)); v.textContent = String(values[name]); };
      control = h('div', { class: 'stepper' }, h('button', { onclick: () => step(-1) }, '−'), v, h('button', { onclick: () => step(1) }, '+'));
    } else if (p.type === 'integer' || p.type === 'number') {
      control = h('input', { type: 'number', min: p.minimum, max: p.maximum, step: p.type === 'integer' ? '1' : 'any', value: p.default, oninput: (e) => { values[name] = e.target.value === '' ? undefined : Number(e.target.value); } });
    } else if (p.type === 'boolean') {
      values[name] = p.default ?? false;
      control = h('div', { class: 'seg' });
      const draw = () => control.replaceChildren(h('button', { class: values[name] ? 'on' : '', onclick: () => { values[name] = true; draw(); } }, 'Yes'), h('button', { class: !values[name] ? 'on' : '', onclick: () => { values[name] = false; draw(); } }, 'No'));
      draw();
    } else if (p.format === 'multiline') {
      control = h('textarea', { rows: 4, maxlength: p.maxLength, oninput: (e) => { values[name] = e.target.value; } });
    } else {
      control = h('input', { maxlength: p.maxLength, value: p.default, oninput: (e) => { values[name] = e.target.value; } });
    }
    body.append(h('div', { class: 'field' }, label, control, p.description && !(p.format === 'media-url') ? h('div', { class: 'small muted', style: 'margin:6px 2px 0' }, p.description) : null));
  }
  const errEl = h('div', { class: 'err' });
  body.append(errEl, h('button', { class: 'btn', onclick: async () => {
    const params = {};
    for (const [k, v] of Object.entries(values)) if (v !== undefined && v !== '') params[k] = v instanceof Set ? [...v] : v;
    try {
      await L.call({ t: 'act', spaceId: sp.id, action: tool.name, params });
      closeModal(); toast('Done ✓');
    } catch (e) { errEl.textContent = e.message; }
  } }, 'Do it'));
  openModal(`${sp.kind === 'lounge' ? '' : sp.emoji + ' '}${tool.title}`, body);
}

// ---------- builder ----------
function builderSheet(changeSpace = null) {
  const L = S.live;
  const body = h('div');
  const describe = h('textarea', { rows: 4, placeholder: changeSpace ? 'Add a skins game and a wooden spoon for last place' : 'Footy tipping for the boys, $10 a week, ladder and a wooden spoon', maxlength: 2000 });
  const examples = changeSpace ? [] : ['Footy tipping', 'Secret Santa', 'Trip planner + kitty', "Who's driving"];
  const startFrom = changeSpace ? null : h('select', {}, h('option', { value: '' }, 'Start from scratch'), h('option', { value: 'golf' }, 'Remix ⛳ Golf'), h('option', { value: 'weekly-video' }, 'Remix 🎥 Weekly video'));
  const tpl = (id, e, label) => h('button', { class: 'tpl', onclick: async () => {
    try {
      const r = await api('POST', `/api/groups/${L.gid}/spaces`, id ? { appId: id } : { name: 'New chat', emoji: '💬' });
      closeModal(); go(`#/g/${L.gid}/s/${r.space.id}`);
    } catch (err) { toast(err.message); }
  } }, h('span', { class: 'e' }, e), label);
  const build = async () => {
    const prompt = describe.value.trim();
    if (!prompt) return describe.focus();
    const steps = ['Designing the state', 'Writing the actions', 'Drawing the page', 'Bots are playtesting…'];
    let i = 0;
    const list = h('div', { class: 'steps' });
    const drawSteps = () => list.replaceChildren(...steps.map((s, j) => h('div', { class: j < i ? 'done' : j === i ? 'now' : '' }, `${j < i ? '✓' : j === i ? '◌' : '·'}  ${s}`)));
    drawSteps();
    const timer = setInterval(() => { if (i < steps.length - 1) { i++; drawSteps(); } }, 9000);
    body.replaceChildren(h('p', { class: 'muted' }, `“${prompt}”`), list, h('p', { class: 'small muted' }, 'This takes a minute or two.'));
    try {
      const { draft } = await api('POST', `/api/groups/${L.gid}/drafts`, { prompt, spaceId: changeSpace?.id, templateId: startFrom?.value || undefined, theme: dark() ? 'dark' : 'light' });
      clearInterval(timer);
      showDraft(draft);
    } catch (e) {
      clearInterval(timer);
      body.replaceChildren(h('div', { class: 'err' }, e.message), h('button', { class: 'btn ghost', onclick: () => { closeModal(); builderSheet(changeSpace); } }, 'Try again'));
    }
  };
  const showDraft = (d) => {
    const name = h('input', { value: d.name, maxlength: 40 });
    const emoji = h('input', { value: d.emoji, maxlength: 4, style: 'width:64px;text-align:center;font-size:22px' });
    body.replaceChildren(
      changeSpace ? null : h('div', { class: 'row field' }, emoji, name),
      h('div', { class: 'preview' }, d.previewUrl ? h('iframe', { src: d.previewUrl, title: 'Preview' }) : h('div', { class: 'pad muted' }, 'No preview')),
      h('div', { class: 'section-h' }, 'What it can do'),
      h('div', { class: 'chips', style: 'flex-wrap:wrap' }, d.tools.filter((t) => !t.system).map((t) => h('span', { class: 'chip' }, t.title))),
      h('div', { style: 'margin:14px 0' }, d.playtest.ok ? h('span', { class: 'pill good' }, `✓ ${d.playtest.moves} bot moves, no crashes`) : h('div', {}, h('span', { class: 'pill bad' }, 'Bots found problems'), h('ul', { class: 'small muted' }, d.playtest.errors.map((e) => h('li', {}, e))))),
      h('div', { class: 'stack' },
        h('button', { class: 'btn', onclick: async () => {
          try {
            const r = await api('POST', `/api/groups/${L.gid}/drafts/${d.id}/publish`, changeSpace ? { spaceId: changeSpace.id } : { name: name.value.trim(), emoji: emoji.value.trim() });
            closeModal(); delete S.ui.frames[r.space.id]; go(`#/g/${L.gid}/s/${r.space.id}`); toast(changeSpace ? 'Updated ✦' : 'Published ✦');
          } catch (e) { toast(e.message); }
        } }, changeSpace ? `Update ${changeSpace.name}` : `Publish to ${L.snap.group.name}`),
        h('button', { class: 'btn ghost', onclick: () => { closeModal(); builderSheet(changeSpace); } }, 'Try again')));
  };
  body.append(
    changeSpace ? null : h('div', {}, h('div', { class: 'section-h', style: 'margin-top:0' }, 'Start with'),
      h('div', { class: 'templates' }, tpl('golf', '⛳', 'Golf'), tpl('weekly-video', '🎥', 'Weekly video'), tpl(null, '💬', 'Just chat'))),
    h('div', { class: 'section-h' }, changeSpace ? 'What should change?' : 'Or describe it'),
    startFrom ? h('div', { style: 'margin-bottom:8px' }, startFrom) : null,
    describe,
    examples.length ? h('div', { class: 'chips', style: 'margin-top:8px;flex-wrap:wrap' }, examples.map((x) => h('button', { class: 'chip', onclick: () => { describe.value = x; describe.focus(); } }, x))) : null,
    h('div', { style: 'margin-top:16px' }, h('button', { class: 'btn', onclick: build }, 'Build it ✦')));
  openModal(changeSpace ? `Change ${changeSpace.name} ✦` : 'New space', body);
}

// ---------- sheets ----------
function inviteSheet(g) {
  const link = `${location.origin}/j/${g.inviteCode}`;
  openModal('Invite your crew', h('div', { class: 'stack' },
    h('p', { class: 'muted', style: 'margin:0' }, 'Send them the link, or have them type the code in the app.'),
    h('div', { class: 'code' }, g.inviteCode),
    h('button', { class: 'btn', onclick: async () => {
      const text = `Join ${g.name} on Shout: ${link}`;
      try { if (navigator.share) await navigator.share({ text }); else { await navigator.clipboard.writeText(text); toast('Copied'); } } catch { /* cancelled */ }
    } }, 'Share invite'),
    h('button', { class: 'btn ghost', onclick: closeModal }, 'Done')));
}

function groupInfoSheet() {
  const L = S.live;
  const g = L.snap.group;
  const online = new Set(L.snap.online || []);
  const tz = h('input', { value: g.tz });
  openModal(`${g.emoji} ${g.name}`, h('div', {},
    h('div', { class: 'code', style: 'font-size:26px' }, g.inviteCode),
    h('div', { style: 'margin:10px 0' }, h('button', { class: 'btn', onclick: () => inviteSheet(g) }, 'Invite people')),
    h('div', { class: 'section-h' }, `${L.snap.members.length} members`),
    h('div', { class: 'card' }, L.snap.members.map((m) => h('div', { class: 'row', style: 'padding:6px 0' }, avatar(m), h('div', { class: 'grow' }, m.name, m.role === 'owner' ? h('span', { class: 'small muted' }, ' · started it') : null),
      online.has(m.id) ? h('span', { class: 'small', style: 'color:var(--good)' }, '● here') : null))),
    h('button', { class: 'card', style: 'display:block;width:100%;text-align:left;margin-top:14px', onclick: agentSettingsSheet },
      h('div', { class: 'row' }, h('div', { class: 'av agent-av' }, L.snap.agent?.emoji || '✦'), h('div', { class: 'grow' }, h('div', { style: 'font-weight:800' }, L.agentName()), h('div', { class: 'small muted' }, 'Your group\'s agent: settings, vault, scheduled tasks')), h('span', { class: 'muted' }, '›'))),
    h('div', { class: 'section-h' }, 'Time zone'),
    h('div', { class: 'row' }, tz, h('button', { class: 'btn small', onclick: async () => { try { await api('PATCH', `/api/groups/${L.gid}`, { tz: tz.value.trim() }); toast('Saved'); } catch (e) { toast(e.message); } } }, 'Save'))));
}

async function agentSettingsSheet() {
  const L = S.live;
  const g = L.gid;
  let settings, secrets, tasks, activity;
  try {
    [settings, secrets, tasks, activity] = await Promise.all([
      api('GET', `/api/groups/${g}/agent`).then((r) => r.agent), api('GET', `/api/groups/${g}/secrets`).then((r) => r.secrets),
      api('GET', `/api/groups/${g}/agent/tasks`).then((r) => r.tasks), api('GET', `/api/groups/${g}/agent/activity`).then((r) => r.activity),
    ]);
  } catch (e) { return toast(e.message); }
  const name = h('input', { value: settings.name, maxlength: 24 });
  const emoji = h('input', { value: settings.emoji, maxlength: 4, style: 'width:64px;text-align:center;font-size:22px' });
  const sites = h('input', { value: settings.allowedHosts.join(', '), placeholder: 'Any site (it can only act on approved ones)' });
  let mode = settings.mode;
  const seg = h('div', { class: 'seg' });
  const drawSeg = () => seg.replaceChildren(...[['off', 'Off'], ['quiet', 'Quiet'], ['helpful', 'Helpful']].map(([v, l]) => h('button', { class: mode === v ? 'on' : '', onclick: () => { mode = v; drawSeg(); } }, l)));
  drawSeg();
  const save = async () => {
    try { await api('PATCH', `/api/groups/${g}/agent`, { name: name.value, emoji: emoji.value, mode, allowedHosts: sites.value.split(',').map((x) => x.trim()).filter(Boolean) }); toast('Saved'); } catch (e) { toast(e.message); }
  };
  const sName = h('input', { placeholder: 'moorepark_member', maxlength: 40 });
  const sDesc = h('input', { placeholder: 'What it is (the agent sees this, never the value)', maxlength: 120 });
  const sVal = h('input', { type: 'password', placeholder: 'Value (write-only)', autocomplete: 'off' });
  const fmt = (t) => new Date(t).toLocaleString([], { weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });
  openModal(`${settings.emoji} ${settings.name}`, h('div', {},
    h('p', { class: 'muted', style: 'margin-top:0' }, `Your group's agent. Mention @${settings.name} and it answers in the chat. It uses a browser to look things up, and only books or buys once someone taps Approve.`),
    h('div', { class: 'row field' }, emoji, name),
    h('div', { class: 'field' }, h('label', {}, 'How chatty'), seg, h('div', { class: 'small muted', style: 'margin-top:6px' }, 'Quiet: only when mentioned. Helpful: also reacts and sometimes offers to help.')),
    h('div', { class: 'field' }, h('label', {}, 'Allowed sites'), sites),
    h('button', { class: 'btn', onclick: save }, 'Save'),
    h('div', { class: 'section-h' }, '🔒 Vault'),
    h('p', { class: 'small muted', style: 'margin-top:0' }, 'Logins and member numbers the agent can type into websites. Encrypted; nobody, including the AI, can read them back.'),
    h('div', { class: 'card' }, secrets.length ? secrets.map((x) => h('div', { class: 'row between', style: 'padding:6px 0' }, h('div', {}, h('div', { style: 'font-weight:700;font-family:ui-monospace,monospace' }, x.name), h('div', { class: 'small muted' }, `${x.description || ''} · added by ${L.member(x.createdBy).name}`)),
      h('button', { class: 'link small', onclick: async () => { await api('DELETE', `/api/groups/${g}/secrets/${x.name}`); closeModal(); agentSettingsSheet(); } }, 'Remove'))) : h('div', { class: 'muted small' }, 'Nothing stored yet.')),
    h('div', { class: 'card stack', style: 'margin-top:10px' }, sName, sDesc, sVal, h('button', { class: 'btn small', onclick: async () => {
      try { await api('POST', `/api/groups/${g}/secrets`, { name: sName.value.trim(), description: sDesc.value.trim(), value: sVal.value }); sVal.value = ''; toast('Stored 🔒'); closeModal(); agentSettingsSheet(); } catch (e) { toast(e.message); }
    } }, 'Add to vault')),
    h('div', { class: 'section-h' }, '⏰ Scheduled'),
    h('div', { class: 'card' }, tasks.length ? tasks.map((t) => h('div', { class: 'row between', style: 'padding:6px 0' }, h('div', { class: 'grow' }, h('div', { style: 'font-weight:600' }, t.prompt), h('div', { class: 'small muted' }, `${t.schedule.every === 'once' ? 'Once' : `Every ${t.schedule.every}`} · next ${fmt(t.next)}`)),
      h('button', { class: 'link small', onclick: async () => { await api('DELETE', `/api/groups/${g}/agent/tasks/${t.id}`); closeModal(); agentSettingsSheet(); } }, 'Cancel'))) : h('div', { class: 'muted small' }, `Nothing scheduled. Try "@${settings.name} every Thursday at 6pm check tee times".`)),
    settings.memory.length ? h('div', {}, h('div', { class: 'section-h' }, '🧠 Memory'), h('div', { class: 'card small' }, settings.memory.map((x) => h('div', { style: 'padding:3px 0' }, `• ${x}`)))) : null,
    h('div', { class: 'section-h' }, 'Activity'),
    h('div', {}, activity.slice(0, 15).map((r) => h('details', { class: 'card', style: 'margin-bottom:8px' }, h('summary', { style: 'cursor:pointer' }, h('span', { class: 'small muted' }, `${fmt(r.at)} · ${r.trigger} · ${L.member(r.by).name}`), h('div', { style: 'font-weight:600' }, r.summary)),
      r.steps.map((st) => h('div', { class: 'small', style: `color:${st.ok ? 'var(--text)' : 'var(--bad)'};padding:2px 0` }, `${st.ok ? '✓' : '✕'} ${st.tool}: ${st.detail}`))))),
  ));
}

function spaceMenu(sp) {
  const L = S.live;
  const item = (label, fn) => h('button', { class: 'card', style: 'display:block;width:100%;text-align:left;margin-bottom:8px;font-weight:600', onclick: fn }, label);
  openModal(`${sp.emoji} ${sp.name}`, h('div', {},
    sp.app ? h('p', { class: 'muted', style: 'margin-top:0' }, `${sp.app.description} · v${sp.app.version}`) : null,
    sp.app ? item('✦  Change this app', () => { closeModal(); builderSheet(sp); }) : null,
    sp.app ? item('↗  Open the page in a new tab', async () => { const v = await api('POST', `/api/groups/${L.gid}/spaces/${sp.id}/view`, { theme: dark() ? 'dark' : 'light' }); window.open(v.url, '_blank'); }) : null,
    sp.app ? item('</>  View source', async () => {
      try {
        const src = await api('GET', `/api/groups/${L.gid}/spaces/${sp.id}/source`);
        openModal(`${sp.name} source (v${src.version})`, h('div', {}, h('p', { class: 'small muted', style: 'margin-top:0' }, 'This app is plain code anyone in the group can change with "Change this app ✦".'),
          h('div', { class: 'section-h' }, 'logic.js · state & actions'), h('pre', { class: 'cmd code-view' }, src.logic), h('div', { class: 'section-h' }, 'view.html · the pinned page'), h('pre', { class: 'cmd code-view' }, src.html)));
      } catch (e) { toast(e.message); }
    }) : null,
    item('🤖  Use with an agent', () => agentSheet(sp)),
    item('✏️  Rename', async () => { const n = prompt('New name', sp.name); if (n) { try { await api('PATCH', `/api/groups/${L.gid}/spaces/${sp.id}`, { name: n }); closeModal(); } catch (e) { toast(e.message); } } }),
    item('🔕  Mute notifications', async () => { await api('POST', `/api/groups/${L.gid}/spaces/${sp.id}/mute`, { muted: true }); toast('Muted'); closeModal(); })));
}

function agentSheet(sp) {
  const mcp = `${location.origin}/mcp`;
  const cmd = `claude mcp add --transport http shout ${mcp} --header "Authorization: Bearer ${S.token}"`;
  const copy = (t) => navigator.clipboard?.writeText(t).then(() => toast('Copied'));
  openModal('Use with an agent', h('div', {},
    h('p', { class: 'muted', style: 'margin-top:0' }, 'Everything in this space is an action, so an agent can do anything you can. Point any MCP client here.'),
    h('div', { class: 'field' }, h('label', {}, 'MCP endpoint'), h('pre', { class: 'cmd' }, mcp)),
    h('div', { class: 'field' }, h('label', {}, 'Your token'), h('pre', { class: 'cmd' }, `${S.token.slice(0, 10)}…`), h('button', { class: 'btn small ghost', onclick: () => copy(S.token) }, 'Copy token')),
    h('div', { class: 'field' }, h('label', {}, 'Claude Code'), h('pre', { class: 'cmd' }, cmd.replace(S.token, '<token>')), h('button', { class: 'btn small ghost', onclick: () => copy(cmd) }, 'Copy command')),
    sp.app ? h('div', {}, h('div', { class: 'section-h' }, `${sp.name} actions`), sp.app.tools.map((t) => h('details', { class: 'card', style: 'margin-bottom:8px' }, h('summary', { style: 'font-weight:700;cursor:pointer' }, `${t.name}${t.system ? ' (automatic)' : ''}`), h('p', { class: 'small muted' }, t.description), h('pre', { class: 'cmd' }, JSON.stringify(t.params, null, 2))))) : null));
}

function settingsSheet() {
  const name = h('input', { value: S.user?.name || '', maxlength: 40 });
  openModal('You', h('div', {},
    h('div', { class: 'row field' }, avatar(S.user), name, h('button', { class: 'btn small', onclick: async () => { try { const r = await api('PATCH', '/api/me', { name: name.value }); S.user = r.user; store.set('shout.user', JSON.stringify(r.user)); toast('Saved'); } catch (e) { toast(e.message); } } }, 'Save')),
    h('div', { class: 'field' }, h('label', {}, 'Server'), h('pre', { class: 'cmd' }, location.origin)),
    h('p', { class: 'small muted' }, 'Test build: there is no account recovery. Signing out forgets you on this browser.'),
    h('button', { class: 'btn ghost', style: 'color:var(--bad)', onclick: () => { if (confirm('Sign out? You won\'t be able to get this account back.')) signOut(); } }, 'Sign out')));
}

function openModal(title, body) {
  closeModal();
  const back = h('div', { class: 'modal-back', onclick: (e) => { if (e.target === back) closeModal(); } },
    h('div', { class: 'modal' }, h('div', { class: 'mh' }, h('h2', { class: 'title' }, title), h('button', { class: 'icon-btn', onclick: closeModal }, '✕')), body));
  $('#modal-root').replaceChildren(back);
}
function closeModal() { $('#modal-root').replaceChildren(); }

route();
