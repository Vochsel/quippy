// Demo websites for the Shout agent's computer: a golf course's tee-time
// booking site and a clothes shop. They are clearly labelled demos, hold their
// state in memory, and exist so the agent can be shown booking and shopping
// end to end without touching a real business.
//   node shout/demo-sites/server.js      → http://localhost:8791
import http from 'node:http';
import { fileURLToPath } from 'node:url';

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
function hash(s) { let h = 2166136261; for (const c of s) h = Math.imul(h ^ c.charCodeAt(0), 16777619) >>> 0; return h; }
const pad = (n) => String(n).padStart(2, '0');

function page(title, brand, body, accent) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<style>
*{box-sizing:border-box}body{margin:0;font:16px/1.5 Georgia,'Times New Roman',serif;background:#f5f3ee;color:#1d2a22}
header{background:${accent};color:#fff;padding:18px 24px;display:flex;align-items:center;gap:14px}header .logo{font:700 24px/1 Georgia,serif;letter-spacing:.02em}
header nav{margin-left:auto;font-family:system-ui,sans-serif;font-size:14px}header a{color:#fff;margin-left:16px;text-decoration:none;opacity:.9}
.demo{background:#fff3cd;color:#5c4400;font:13px system-ui,sans-serif;text-align:center;padding:6px}
main{max-width:860px;margin:0 auto;padding:28px 20px}h1{font-weight:700;margin:0 0 10px}h2{margin:28px 0 10px}
.card{background:#fff;border:1px solid #e3ded3;border-radius:10px;padding:20px;margin:14px 0}
label{display:block;font:600 13px system-ui,sans-serif;margin:12px 0 4px;color:#4a5a50}
input,select{font:16px system-ui,sans-serif;padding:10px 12px;border:1px solid #cfc8b8;border-radius:8px;width:100%;max-width:360px;background:#fff}
button,.btn{display:inline-block;font:700 15px system-ui,sans-serif;background:${accent};color:#fff;border:0;border-radius:8px;padding:11px 20px;margin-top:16px;cursor:pointer;text-decoration:none}
table{width:100%;border-collapse:collapse;font-family:system-ui,sans-serif;background:#fff;border-radius:10px;overflow:hidden}
th,td{padding:11px 12px;border-bottom:1px solid #eee;text-align:left}th{background:#f0ece3;font-size:13px;text-transform:uppercase;letter-spacing:.04em;color:#5d6b62}
td .btn{margin:0;padding:7px 14px;font-size:14px}.full{color:#9a9a9a}.price{font-weight:700}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:16px}.prod{background:#fff;border:1px solid #e3ded3;border-radius:10px;padding:14px;font-family:system-ui,sans-serif}
.prod h3{font:700 16px system-ui,sans-serif;margin:8px 0 2px}.was{text-decoration:line-through;color:#999;margin-left:6px;font-weight:400}.sale{color:#b3261e}
.ok{background:#e7f5ec;border:1px solid #b7dfc4}.err{background:#fde8e6;border:1px solid #f2b8b2;color:#7a1c14}
.muted{color:#6b756f;font-family:system-ui,sans-serif;font-size:14px}
</style></head><body><div class="demo">Demo website for the Shout agent. Not a real business: nothing here is actually booked or sold.</div>
<header><span class="logo">${brand}</span><nav>${body.nav || ''}</nav></header><main>${body.main}</main></body></html>`;
}

// ---------------- Moore Park Golf (demo) ----------------
const GOLF = '#1f5e3b';
const bookings = [];

function teeTimes(date, players) {
  const d = new Date(`${date}T12:00:00`);
  const weekend = [0, 6].includes(d.getDay());
  const out = [];
  for (let m = 6 * 60; m <= 10 * 60; m += 8) {
    const t = `${pad(Math.floor(m / 60))}:${pad(m % 60)}`;
    const h = hash(date + t);
    const left = h % 7 === 0 ? 0 : 1 + (h % 4);
    const booked = bookings.filter((b) => b.date === date && b.time === t).reduce((a, b) => a + b.players, 0);
    const spots = Math.max(0, left - booked);
    const base = m < 7 * 60 ? 58 : m < 9 * 60 ? 68 : 62;
    out.push({ time: t, spots, price: base + (weekend ? 6 : 0), ok: spots >= players });
  }
  return out;
}

function golf(req, url, body) {
  const nav = '<a href="/moorepark">Tee times</a><a href="/moorepark">Membership</a><a href="/moorepark">Course</a>';
  const p = url.pathname;
  if (p === '/moorepark' || p === '/moorepark/') {
    const sat = new Date(); sat.setDate(sat.getDate() + ((6 - sat.getDay() + 7) % 7 || 7));
    const iso = `${sat.getFullYear()}-${pad(sat.getMonth() + 1)}-${pad(sat.getDate())}`;
    return page('Moore Park Golf — Book a tee time', '⛳ Moore Park Golf', { nav, main: `
<h1>Book a tee time</h1><p class="muted">18 holes · public course · members save at the pro shop</p>
<form class="card" method="get" action="/moorepark/tee-times">
<label for="date">Date</label><input id="date" name="date" type="date" value="${iso}">
<label for="players">Players</label><select id="players" name="players">${[1, 2, 3, 4].map((n) => `<option ${n === 2 ? 'selected' : ''}>${n}</option>`).join('')}</select>
<br><button type="submit">Find tee times</button></form>` }, GOLF);
  }
  if (p === '/moorepark/tee-times') {
    const date = url.searchParams.get('date') || '';
    const players = Math.min(4, Math.max(1, Number(url.searchParams.get('players')) || 2));
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return page('Error', '⛳ Moore Park Golf', { nav, main: '<div class="card err">Pick a date.</div>' }, GOLF);
    const d = new Date(`${date}T12:00:00`);
    const rows = teeTimes(date, players).map((t) => `<tr><td><strong>${t.time}</strong></td><td>18 holes</td><td class="price">$${t.price}</td><td>${t.spots ? `${t.spots} spot${t.spots > 1 ? 's' : ''}` : '<span class="full">Full</span>'}</td>
<td>${t.ok ? `<a class="btn" href="/moorepark/book?date=${date}&time=${t.time}&players=${players}">Book ${t.time}</a>` : '<span class="full">—</span>'}</td></tr>`).join('');
    return page(`Tee times ${date}`, '⛳ Moore Park Golf', { nav, main: `
<h1>Tee times: ${DAYS[d.getDay()]} ${d.getDate()} ${d.toLocaleString('en-AU', { month: 'long' })}</h1><p class="muted">${players} player${players > 1 ? 's' : ''} · price per player · <a href="/moorepark">change</a></p>
<table><tr><th>Time</th><th>Round</th><th>Price</th><th>Availability</th><th></th></tr>${rows}</table>` }, GOLF);
  }
  if (p === '/moorepark/book' && req.method === 'GET') {
    const date = url.searchParams.get('date'), time = url.searchParams.get('time'), players = Number(url.searchParams.get('players')) || 2;
    const t = teeTimes(date, players).find((x) => x.time === time);
    if (!t || !t.ok) return page('Unavailable', '⛳ Moore Park Golf', { nav, main: '<div class="card err">That tee time is no longer available.</div>' }, GOLF);
    return page('Confirm your booking', '⛳ Moore Park Golf', { nav, main: `
<h1>Confirm your booking</h1>
<div class="card"><strong>${esc(date)} at ${esc(time)}</strong> · ${players} players · 18 holes · $${t.price} per player · <strong>$${t.price * players} total</strong><br><span class="muted">Pay at the pro shop on the day.</span></div>
<form class="card" method="post" action="/moorepark/book">
<input type="hidden" name="date" value="${esc(date)}"><input type="hidden" name="time" value="${esc(time)}"><input type="hidden" name="players" value="${players}">
<label for="name">Lead player name</label><input id="name" name="name" autocomplete="name">
<label for="member">Member number</label><input id="member" name="member" type="password" placeholder="MP0000000">
<label for="mobile">Mobile (optional)</label><input id="mobile" name="mobile" type="tel">
<br><button type="submit">Confirm booking</button></form>` }, GOLF);
  }
  if (p === '/moorepark/book' && req.method === 'POST') {
    const f = new URLSearchParams(body);
    const players = Number(f.get('players')) || 2;
    const t = teeTimes(f.get('date'), players).find((x) => x.time === f.get('time'));
    if (!/^MP\d{5,}$/i.test(f.get('member') || '')) return page('Booking failed', '⛳ Moore Park Golf', { nav, main: '<div class="card err">That member number wasn\'t recognised.</div>' }, GOLF);
    if (!t || !t.ok) return page('Booking failed', '⛳ Moore Park Golf', { nav, main: '<div class="card err">That tee time was just taken.</div>' }, GOLF);
    const ref = `MP-${10000 + (hash(f.get('date') + f.get('time') + f.get('name') + bookings.length) % 89999)}`;
    bookings.push({ ref, date: f.get('date'), time: f.get('time'), players, name: f.get('name'), at: Date.now() });
    return page('Booking confirmed', '⛳ Moore Park Golf', { nav, main: `
<h1>Booking confirmed ✓</h1><div class="card ok"><p style="font-size:22px;margin:0"><strong>Reference ${ref}</strong></p>
<p>${esc(f.get('date'))} at ${esc(f.get('time'))} · ${players} players · 18 holes<br>Lead player: ${esc(f.get('name') || '—')}<br>Total $${t.price * players}, pay at the pro shop.</p></div>
<p class="muted">Please arrive 15 minutes before your tee time.</p>` }, GOLF);
  }
  if (p === '/moorepark/bookings.json') return { json: bookings };
  return null;
}

// ---------------- Fairway Threads (demo shop) ----------------
const SHOP = '#22324a';
let sale = false;
const PRODUCTS = [
  { id: 'navy-polo', name: 'Club Polo', colour: 'Navy', hex: '#1f2f57', price: 54, salePrice: 39 },
  { id: 'white-polo', name: 'Club Polo', colour: 'White', hex: '#f4f4f4', price: 54 },
  { id: 'green-polo', name: 'Club Polo', colour: 'Fairway green', hex: '#2f6b45', price: 54 },
  { id: 'stripe-polo', name: 'Stripe Performance Polo', colour: 'Navy/White', hex: '#33467a', price: 69 },
  { id: 'cap', name: 'Tour Cap', colour: 'Black', hex: '#222', price: 29 },
  { id: 'quarter-zip', name: 'Quarter-Zip Pullover', colour: 'Charcoal', hex: '#444b52', price: 89 },
];
const priceOf = (p) => (sale && p.salePrice ? p.salePrice : p.price);
function shirt(hex) {
  return `<svg viewBox="0 0 120 110" width="100%" height="150" aria-hidden="true"><rect width="120" height="110" rx="8" fill="#eef1f5"/><path d="M40 18 L52 12 Q60 22 68 12 L80 18 L98 32 L88 46 L82 42 L82 96 L38 96 L38 42 L32 46 L22 32 Z" fill="${hex}" stroke="#00000022"/><path d="M52 12 Q60 22 68 12 L64 26 L56 26 Z" fill="#ffffff55"/></svg>`;
}
function shop(req, url, body) {
  const nav = '<a href="/threads">Men</a><a href="/threads">Women</a><a href="/threads/search?q=polo">Polos</a>';
  const p = url.pathname;
  const card = (x) => `<div class="prod">${shirt(x.hex)}<h3><a href="/threads/p/${x.id}">${esc(x.name)} – ${esc(x.colour)}</a></h3><div class="muted">${esc(x.colour)} · S–XXL</div>
<div class="price ${sale && x.salePrice ? 'sale' : ''}">$${priceOf(x)}${sale && x.salePrice ? `<span class="was">$${x.price}</span>` : ''}</div></div>`;
  if (p === '/threads' || p === '/threads/') {
    return page('Fairway Threads', '🧢 Fairway Threads', { nav, main: `<h1>Golf clothing that looks good at the 19th</h1>
<form class="card" method="get" action="/threads/search"><label for="q">Search</label><input id="q" name="q" placeholder="polo, cap…"><br><button>Search</button></form>
<h2>Popular</h2><div class="grid">${PRODUCTS.slice(0, 3).map(card).join('')}</div>` }, SHOP);
  }
  if (p === '/threads/search') {
    const q = (url.searchParams.get('q') || '').toLowerCase().trim();
    const hits = PRODUCTS.filter((x) => !q || `${x.name} ${x.colour}`.toLowerCase().includes(q) || (q.includes('polo') && /polo/i.test(x.name)) || q.split(/\s+/).some((w) => w.length > 2 && `${x.name} ${x.colour}`.toLowerCase().includes(w)));
    return page(`Search: ${q}`, '🧢 Fairway Threads', { nav, main: `<h1>${hits.length} result${hits.length === 1 ? '' : 's'} for “${esc(q)}”</h1><div class="grid">${hits.map(card).join('') || '<p>No matches.</p>'}</div>` }, SHOP);
  }
  const pm = p.match(/^\/threads\/p\/([a-z-]+)$/);
  if (pm) {
    const x = PRODUCTS.find((y) => y.id === pm[1]);
    if (!x) return null;
    return page(x.name, '🧢 Fairway Threads', { nav, main: `<div class="grid"><div>${shirt(x.hex)}</div><div><h1>${esc(x.name)}</h1><p class="muted">${esc(x.colour)} · breathable piqué · S–XXL</p>
<p class="price ${sale && x.salePrice ? 'sale' : ''}" style="font-size:24px">$${priceOf(x)}${sale && x.salePrice ? `<span class="was">$${x.price}</span>` : ''}</p>
<form method="post" action="/threads/cart"><input type="hidden" name="id" value="${x.id}"><label for="size">Size</label><select id="size" name="size"><option>S</option><option selected>M</option><option>L</option><option>XL</option></select>
<label for="qty">Quantity</label><input id="qty" name="qty" type="number" value="1" min="1" max="12"><br><button>Add to cart</button></form></div></div>` }, SHOP);
  }
  if (p === '/threads/cart' && req.method === 'POST') {
    const f = new URLSearchParams(body);
    const x = PRODUCTS.find((y) => y.id === f.get('id'));
    return page('Added', '🧢 Fairway Threads', { nav, main: `<div class="card ok">Added ${esc(f.get('qty'))} × ${esc(x?.name)} (${esc(f.get('size'))}) to your cart. <em>Demo: no checkout.</em></div>` }, SHOP);
  }
  if (p === '/threads/admin/sale') { sale = url.searchParams.get('on') === '1'; return { json: { sale } }; }
  return null;
}

export function startDemoSites({ port = 8791, host = '0.0.0.0' } = {}) {
  const server = http.createServer(async (req, res) => {
    let body = '';
    for await (const c of req) body += c;
    const url = new URL(req.url, `http://${req.headers.host}`);
    // Each demo site also answers at its own host name (moorepark.demo, fairwaythreads.demo).
    const host = (req.headers.host || '').split(':')[0];
    const prefix = host.startsWith('moorepark') ? '/moorepark' : host.startsWith('fairwaythreads') ? '/threads' : '';
    if (prefix && !url.pathname.startsWith(prefix)) url.pathname = prefix + (url.pathname === '/' ? '' : url.pathname);
    let out = golf(req, url, body) || shop(req, url, body);
    if (url.pathname === '/') out = page('Demo sites', 'Demo sites', { main: '<h1>Demo sites for the Shout agent</h1><ul><li><a href="/moorepark">⛳ Moore Park Golf: tee times</a></li><li><a href="/threads">🧢 Fairway Threads: golf clothing</a></li></ul>' }, '#444');
    if (!out) { res.writeHead(404, { 'content-type': 'text/plain' }); return res.end('Not found'); }
    if (out.json) { res.writeHead(200, { 'content-type': 'application/json' }); return res.end(JSON.stringify(out.json)); }
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(out);
  });
  return new Promise((r) => server.listen(port, host, () => r(server)));
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  startDemoSites({ port: Number(process.env.DEMO_PORT) || 8791 }).then((s) => console.log(`Demo sites on http://localhost:${s.address().port}`));
}
