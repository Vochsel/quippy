// The agent's computer: a real (headless) browser driven by a model, step by
// step, from compact snapshots of the page. Runtime-agnostic: the runtime
// supplies a driver (Playwright on Node, Browser Rendering on Cloudflare).
//
// Safety is enforced below the model:
//   research mode  every non-GET request is blocked at the network layer, so it
//                  can search and read but never submit, book or buy
//   act mode       only with an approval a member granted; non-GET requests only
//                  to that approval's host
//   private hosts  internal addresses are blocked unless explicitly allowed
//   secrets        typed by {{secret:name}} placeholder, swapped in inside the
//                  browser, redacted from everything read back

// Runs in the page: tags interactive elements with refs and returns a compact view.
export const SNAPSHOT_JS = `(() => {
  const sel = 'a[href],button,input,select,textarea,[role=button],[role=link],summary';
  const out = [];
  let n = 0;
  for (const el of document.querySelectorAll(sel)) {
    const r = el.getBoundingClientRect();
    const st = getComputedStyle(el);
    if (el.type === 'hidden' || st.visibility === 'hidden' || st.display === 'none' || (r.width === 0 && r.height === 0)) continue;
    const ref = 'e' + (++n);
    el.setAttribute('data-shout-ref', ref);
    const own = (el.getAttribute('aria-label') || el.innerText || el.placeholder || el.title || '').trim().replace(/\\s+/g, ' ').slice(0, 80);
    let label = own || (el.name || el.value || '').slice(0, 60);
    const l = (el.id && document.querySelector('label[for="' + el.id + '"]')) || el.closest('label');
    if (l && l !== el) { const lt = l.innerText.trim().replace(/\\s+/g, ' ').slice(0, 60); label = lt + (own && own !== lt ? ' (' + own + ')' : ''); }
    const item = { ref, tag: el.tagName.toLowerCase(), label };
    if (el.tagName === 'INPUT') { item.type = el.type; if (el.type !== 'password') item.value = el.value; else item.filled = !!el.value; }
    if (el.tagName === 'SELECT') { item.options = [...el.options].map((o) => o.text).slice(0, 25); item.value = el.options[el.selectedIndex] ? el.options[el.selectedIndex].text : ''; }
    if (el.tagName === 'A') item.href = el.getAttribute('href');
    out.push(item);
    if (out.length >= 150) break;
  }
  const text = document.body ? document.body.innerText.replace(/\\n{3,}/g, '\\n\\n').slice(0, 7000) : '';
  return { url: location.href, title: document.title, text, elements: out };
})()`;

const PRIVATE = /^(localhost|127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|0\.|\[?::1\]?|\[?fc|\[?fd|metadata\.google\.internal)/i;

// Network policy used by every driver.
export function makePolicy({ mode, actHost, allowPrivateHosts = [] }) {
  const blocked = [];
  const state = { submitted: 0 };
  return {
    blocked,
    state,
    check(method, rawUrl) {
      let u;
      try { u = new URL(rawUrl); } catch { return { ok: false, why: 'bad url' }; }
      if (!/^https?:$/.test(u.protocol)) return { ok: ['data:', 'blob:', 'about:'].includes(u.protocol) };
      if (PRIVATE.test(u.hostname) && !allowPrivateHosts.includes(u.host)) {
        blocked.push(`private ${u.host}`);
        return { ok: false, why: 'private address' };
      }
      const m = String(method).toUpperCase();
      if (!['GET', 'HEAD', 'OPTIONS'].includes(m)) {
        if (mode !== 'act' || u.host !== actHost) {
          blocked.push(`${m} ${u.host}${u.pathname}`);
          return { ok: false, why: mode === 'act' ? 'outside the approved site' : 'research mode' };
        }
        state.submitted++;
      }
      return { ok: true };
    },
  };
}

function compact(snap, secrets) {
  const redact = (s) => {
    let t = String(s ?? '');
    for (const v of secrets.values()) if (v && v.length >= 3) t = t.split(v).join('•••');
    return t;
  };
  const els = snap.elements.map((e) => {
    let line = `${e.ref} [${e.tag}${e.type ? `:${e.type}` : ''}] "${redact(e.label)}"`;
    if (e.href) line += ` → ${e.href.slice(0, 90)}`;
    if (e.value !== undefined && e.value !== '') line += ` value="${redact(e.value).slice(0, 40)}"`;
    if (e.filled) line += ' (filled)';
    if (e.options) line += ` options=[${e.options.join(' | ').slice(0, 200)}]`;
    return line;
  }).join('\n');
  return `URL: ${snap.url}\nTitle: ${redact(snap.title)}\n\nInteractive elements:\n${els || '(none)'}\n\nPage text:\n${redact(snap.text).slice(0, 5000)}`;
}

const TOOLS = [
  { name: 'goto', description: 'Open a URL.', parameters: { type: 'object', properties: { url: { type: 'string' } }, required: ['url'] } },
  { name: 'click', description: 'Click an element by its ref (e.g. "e12").', parameters: { type: 'object', properties: { ref: { type: 'string' } }, required: ['ref'] } },
  { name: 'type', description: 'Type text into an input by ref (replaces its contents). Use {{secret:name}} for vault secrets.', parameters: { type: 'object', properties: { ref: { type: 'string' }, text: { type: 'string' } }, required: ['ref', 'text'] } },
  { name: 'select', description: 'Choose an option (by its visible text) in a select by ref.', parameters: { type: 'object', properties: { ref: { type: 'string' }, option: { type: 'string' } }, required: ['ref', 'option'] } },
  { name: 'back', description: 'Go back one page.', parameters: { type: 'object', properties: {} } },
  { name: 'finish', description: 'Stop and report. result: what you found or did, with the key facts (times, prices, references, links).', parameters: { type: 'object', properties: { result: { type: 'string' } }, required: ['result'] } },
  { name: 'fail', description: 'Stop because the goal cannot be done; say why.', parameters: { type: 'object', properties: { reason: { type: 'string' } }, required: ['reason'] } },
];

// Run a browsing task. driver.open() → session; onStep({line, screenshot}) after each step.
export async function runComputer({ llm, driver, goal, startUrl, mode = 'research', actHost = null, plan = '', approvedBy = '', secrets = new Map(), secretInfo = [], allowPrivateHosts = [], onStep = async () => {}, maxSteps = 18, log = console }) {
  const session = await driver.open({ mode, actHost, allowPrivateHosts });
  const history = [];
  const usedSecrets = new Set();
  const visits = new Map();
  const step = async (line) => {
    history.push(line);
    let shot = null;
    try { shot = await session.screenshot(); } catch { /* page gone */ }
    await onStep({ line, screenshot: shot });
  };
  try {
    if (startUrl) {
      const r = await session.goto(startUrl);
      await step(r.ok ? `Opened ${shortUrl(startUrl)}` : `Couldn't open ${shortUrl(startUrl)}: ${r.why || 'blocked'}`);
    }
    const system = [
      'You operate a web browser for an AI agent in a friend group chat. Work efficiently and finish in as few steps as possible.',
      `Goal: ${goal}`,
      mode === 'act'
        ? `Mode: ACT. ${approvedBy || 'A group member'} tapped Approve in the group chat for exactly this plan: ${plan}. That approval covers the final Confirm/Book/Buy click: clicking it IS the job, so do not stop at a review or confirmation form and do not ask again. Do it on ${actHost} only, nothing beyond the plan. Finish only once you can see the outcome (a confirmation page, a reference number, or a clear error message).`
        : 'Mode: RESEARCH. You can search and read, but anything that submits, books or buys is blocked. Do not open booking or checkout forms: as soon as you can see the options (times, prices, availability, product details), finish and report them, including the best few options and the link where it would be booked.',
      secretInfo.length ? `Vault secrets you can type with {{secret:NAME}}: ${secretInfo.map((s) => `${s.name}${s.description ? ` (${s.description})` : ''}`).join(', ')}. Never write secret values anywhere else.` : 'No vault secrets are available.',
      'Each turn you see the current page: interactive elements with refs, and its text. Use exactly one tool per turn.',
    ].join('\n');
    for (let i = 0; i < maxSteps; i++) {
      let snap;
      try { snap = await session.snapshot(); } catch (e) { snap = { url: '', title: '', text: `(page error: ${e.message})`, elements: [] }; }
      const blocked = session.takeBlocked();
      const key = (snap.url || '').split('#')[0];
      visits.set(key, (visits.get(key) || 0) + 1);
      const circling = visits.get(key) >= 3;
      const user = [
        history.length ? `Steps so far:\n${history.map((h, n) => `${n + 1}. ${h}`).join('\n')}` : '',
        circling ? '⚠ You have been on this page several times. Stop going in circles: finish now with what you have found so far.' : '',
        blocked.length ? `⚠ Blocked by the safety layer: ${blocked.join(', ')}${mode === 'research' ? ' (research mode cannot submit; finish and report what you found).' : '.'}` : '',
        `Current page:\n${compact(snap, secrets)}`,
      ].filter(Boolean).join('\n\n');
      const r = await llm.chatTools({ system, messages: [{ role: 'user', content: user }], tools: TOOLS, maxTokens: 700, model: llm.cfg.computerModel || llm.cfg.model });
      const call = r.toolCalls[0];
      if (!call) {
        return { ok: true, result: r.content || 'Done.', url: snap.url, steps: history, usedSecrets: [...usedSecrets], submitted: session.submitted() };
      }
      const a = call.args || {};
      if (call.name === 'finish') {
        await step('Finished');
        return { ok: true, result: String(a.result || '').slice(0, 2000), url: snap.url, steps: history, usedSecrets: [...usedSecrets], submitted: session.submitted() };
      }
      if (call.name === 'fail') {
        await step(`Stopped: ${a.reason}`);
        return { ok: false, result: String(a.reason || 'Could not finish').slice(0, 800), url: snap.url, steps: history, usedSecrets: [...usedSecrets], submitted: session.submitted() };
      }
      const label = (ref) => snap.elements.find((e) => e.ref === ref)?.label || ref;
      try {
        if (call.name === 'goto') {
          const g = await session.goto(String(a.url));
          await step(g.ok ? `Opened ${shortUrl(a.url)}` : `Blocked ${shortUrl(a.url)} (${g.why})`);
        } else if (call.name === 'click') {
          await session.click(String(a.ref));
          await step(`Clicked "${label(a.ref).slice(0, 40)}"`);
        } else if (call.name === 'type') {
          let text = String(a.text ?? '');
          const names = [...text.matchAll(/\{\{secret:([a-z0-9_]+)\}\}/g)].map((m) => m[1]);
          for (const n of names) {
            if (!secrets.has(n)) throw new Error(`No vault secret named ${n}`);
            text = text.split(`{{secret:${n}}}`).join(secrets.get(n));
            usedSecrets.add(n);
          }
          await session.type(String(a.ref), text);
          await step(names.length ? `Filled "${label(a.ref).slice(0, 30)}" from the vault 🔒` : `Typed "${String(a.text).slice(0, 30)}" into "${label(a.ref).slice(0, 30)}"`);
        } else if (call.name === 'select') {
          await session.select(String(a.ref), String(a.option));
          await step(`Chose "${String(a.option).slice(0, 30)}"`);
        } else if (call.name === 'back') {
          await session.back();
          await step('Went back');
        }
      } catch (e) {
        history.push(`(error: ${e.message.slice(0, 120)})`);
      }
    }
    return { ok: false, result: 'Ran out of steps before finishing.', url: '', steps: history, usedSecrets: [...usedSecrets], submitted: session.submitted() };
  } finally {
    await session.close().catch(() => {});
  }
}

export function shortUrl(u) {
  try { const x = new URL(u); return `${x.host}${x.pathname === '/' ? '' : x.pathname}`.slice(0, 60); } catch { return String(u).slice(0, 60); }
}
