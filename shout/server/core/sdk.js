// The pinned-page runtime: the `window.shout` SDK (served at /sdk.js) and the
// wrapper that turns an app's HTML into a page with theme variables + CSP.

export const THEMES = {
  light: { bg: '#F7F4EF', surface: '#FFFFFF', 'surface-2': '#EFEAE2', text: '#1B1712', muted: '#7A7065', border: '#E4DDD2', accent: '#FF5A1F', 'accent-text': '#FFFFFF', good: '#1E8E5A', bad: '#D93B3B' },
  dark: { bg: '#12100E', surface: '#1C1916', 'surface-2': '#26221E', text: '#F4EFE8', muted: '#A0968A', border: '#2F2A25', accent: '#FF6A33', 'accent-text': '#FFFFFF', good: '#3DBE7E', bad: '#FF6B6B' },
};

const esc = (s) => String(s).replace(/[<>&"']/g, (c) => ({ '<': '\\u003c', '>': '\\u003e', '&': '\\u0026', '"': '\\u0022', "'": '\\u0027' }[c]));

export function renderPage(def, { groupId, spaceId, token, theme = 'light', inset = 0, preview = false }) {
  const t = THEMES[theme === 'dark' ? 'dark' : 'light'];
  const vars = Object.entries(t).map(([k, v]) => `--${k}:${v}`).join(';');
  const cfg = { group: groupId, space: spaceId, token, theme: theme === 'dark' ? 'dark' : 'light', inset: Number(inset) || 0, preview };
  const head = `<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">`
    + `<meta name="color-scheme" content="${cfg.theme}">`
    + `<style id="shout-theme">:root{${vars};--radius:18px;--font:-apple-system,BlinkMacSystemFont,"SF Pro Rounded","Segoe UI",Roboto,system-ui,sans-serif;--inset:${cfg.inset}px;color-scheme:${cfg.theme}}html,body{background:var(--bg);color:var(--text);font-family:var(--font)}</style>`
    + `<script>window.__SHOUT__=JSON.parse("${esc(JSON.stringify(cfg))}")</script>`
    + `<script src="/sdk.js"></script>`;
  const html = String(def.html || '<!doctype html><html><head></head><body></body></html>');
  if (/<head[^>]*>/i.test(html)) return html.replace(/<head[^>]*>/i, (m) => `${m}${head}`);
  if (/<html[^>]*>/i.test(html)) return html.replace(/<html[^>]*>/i, (m) => `${m}<head>${head}</head>`);
  return `<!doctype html><html><head>${head}</head><body>${html}</body></html>`;
}

export function pageHeaders(origin) {
  const host = origin.replace(/^https?:\/\//, '');
  return {
    'content-type': 'text/html; charset=utf-8',
    'cache-control': 'no-store',
    'content-security-policy': [
      "default-src 'self'",
      "script-src 'self' 'unsafe-inline'",
      "style-src 'self' 'unsafe-inline'",
      "img-src 'self' data: blob:",
      "media-src 'self' data: blob:",
      "font-src 'self' data:",
      `connect-src 'self' ws://${host} wss://${host}`,
      "form-action 'none'",
      "base-uri 'none'",
    ].join('; '),
  };
}

export const SDK_SOURCE = String.raw`(function () {
  'use strict';
  var cfg = window.__SHOUT__ || {};
  var listeners = [];
  var pending = {};
  var seq = 0;
  var ws = null;
  var backoff = 1000;
  var resolveReady;
  var shout = window.shout = {
    ready: new Promise(function (r) { resolveReady = r; }),
    state: null, version: 0, me: null, members: [], space: null, group: null, tools: [],
    preview: !!cfg.preview, theme: cfg.theme || 'light',
  };

  function bridge(msg) {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.shout) window.webkit.messageHandlers.shout.postMessage(msg);
      else if (window.ShoutAndroid && window.ShoutAndroid.postMessage) window.ShoutAndroid.postMessage(JSON.stringify(msg));
      else if (window.parent && window.parent !== window) window.parent.postMessage({ shout: msg }, location.origin);
    } catch (e) { /* no host */ }
  }

  function emit(info) {
    for (var i = 0; i < listeners.length; i++) {
      try { listeners[i](shout.state, info || {}); } catch (e) { console.error(e); }
    }
  }

  function connect() {
    var url = (location.protocol === 'https:' ? 'wss://' : 'ws://') + location.host + '/ws?group=' + encodeURIComponent(cfg.group) + '&view=' + encodeURIComponent(cfg.token);
    ws = new WebSocket(url);
    ws.onopen = function () { backoff = 1000; };
    ws.onmessage = function (ev) {
      var m;
      try { m = JSON.parse(ev.data); } catch (e) { return; }
      if (m.t === 'snapshot') {
        shout.me = m.me; shout.members = m.members || []; shout.group = m.group;
        shout.space = (m.spaces || [])[0] || null;
        shout.tools = (shout.space && shout.space.app && shout.space.app.tools) || [];
        var st = (m.states || {})[cfg.space] || {};
        shout.state = st.state; shout.version = st.version || 0;
        resolveReady(shout);
        emit({ by: null, action: 'snapshot' });
      } else if (m.t === 'state' && m.spaceId === cfg.space) {
        shout.state = m.state.state; shout.version = m.state.version;
        emit({ by: m.by, action: m.action });
      } else if (m.t === 'members') {
        shout.members = m.members || [];
        emit({ by: null, action: 'members' });
      } else if (m.t === 'ack' && pending[m.clientId]) {
        var p = pending[m.clientId]; delete pending[m.clientId];
        if (m.ok) p.resolve(m.result && m.result.state !== undefined ? m.result.state : m.result);
        else p.reject(new Error(m.error || 'Failed'));
      } else if (m.t === 'error') {
        console.warn('shout:', m.error);
      }
    };
    ws.onclose = function () {
      for (var k in pending) { pending[k].reject(new Error('Connection lost — try again')); delete pending[k]; }
      setTimeout(connect, backoff);
      backoff = Math.min(backoff * 2, 30000);
    };
  }

  shout.subscribe = function (fn) {
    listeners.push(fn);
    if (shout.state !== null && shout.state !== undefined) { try { fn(shout.state, { action: 'snapshot' }); } catch (e) { console.error(e); } }
    return function () { listeners = listeners.filter(function (f) { return f !== fn; }); };
  };

  shout.act = function (action, params) {
    return shout.ready.then(function () {
      return new Promise(function (resolve, reject) {
        if (!ws || ws.readyState !== 1) return reject(new Error('Not connected yet'));
        var id = 'c' + (++seq) + '_' + Date.now().toString(36);
        pending[id] = { resolve: resolve, reject: reject };
        ws.send(JSON.stringify({ t: 'act', spaceId: cfg.space, action: action, params: params || {}, clientId: id }));
        setTimeout(function () { if (pending[id]) { pending[id].reject(new Error('Timed out')); delete pending[id]; } }, 20000);
      });
    });
  };

  shout.upload = function (file, onProgress) {
    return new Promise(function (resolve, reject) {
      var xhr = new XMLHttpRequest();
      xhr.open('POST', '/api/media?group=' + encodeURIComponent(cfg.group));
      xhr.setRequestHeader('Authorization', 'Bearer ' + cfg.token);
      xhr.setRequestHeader('Content-Type', file.type || 'application/octet-stream');
      xhr.upload.onprogress = function (e) { if (e.lengthComputable && onProgress) onProgress(e.loaded / e.total); };
      xhr.onload = function () {
        var body = {};
        try { body = JSON.parse(xhr.responseText); } catch (e) { /* ignore */ }
        if (xhr.status >= 200 && xhr.status < 300) {
          // Store host-independent paths in app state, so friends reaching the
          // server by a different address (LAN IP, custom domain) can load them.
          try { var u = new URL(body.url); if (u.pathname.indexOf('/media/') === 0) body.url = u.pathname; } catch (e) { /* keep as is */ }
          resolve(body);
        } else reject(new Error(body.error || 'Upload failed'));
      };
      xhr.onerror = function () { reject(new Error('Upload failed — check your connection')); };
      xhr.send(file);
    });
  };

  shout.member = function (id) {
    for (var i = 0; i < shout.members.length; i++) if (shout.members[i].id === id) return shout.members[i];
    return { id: id, name: 'Someone', color: '#9A8F84', avatarUrl: null };
  };

  shout.haptic = function (style) { bridge({ type: 'haptic', style: style || 'light' }); };
  shout.openChat = function () { bridge({ type: 'openChat' }); };

  shout.confirm = function (message, okLabel) {
    return new Promise(function (resolve) {
      var wrap = document.createElement('div');
      wrap.setAttribute('style', 'position:fixed;inset:0;z-index:99999;background:rgba(0,0,0,.4);display:flex;align-items:center;justify-content:center;padding:24px;font-family:var(--font)');
      var box = document.createElement('div');
      box.setAttribute('style', 'background:var(--surface);color:var(--text);border-radius:20px;padding:20px;max-width:320px;width:100%;box-shadow:0 10px 40px rgba(0,0,0,.25)');
      var p = document.createElement('div');
      p.textContent = message;
      p.setAttribute('style', 'font-size:17px;font-weight:600;margin-bottom:16px;line-height:1.35');
      var row = document.createElement('div');
      row.setAttribute('style', 'display:flex;gap:8px');
      function btn(label, primary, val) {
        var b = document.createElement('button');
        b.textContent = label;
        b.setAttribute('style', 'flex:1;padding:12px;border:0;border-radius:12px;font:inherit;font-weight:700;' + (primary ? 'background:var(--accent);color:var(--accent-text)' : 'background:var(--surface-2);color:var(--text)'));
        b.onclick = function () { wrap.remove(); resolve(val); };
        return b;
      }
      row.appendChild(btn('Cancel', false, false));
      row.appendChild(btn(okLabel || 'OK', true, true));
      box.appendChild(p); box.appendChild(row); wrap.appendChild(box);
      document.body.appendChild(wrap);
    });
  };

  var rtf = (typeof Intl !== 'undefined' && Intl.RelativeTimeFormat) ? new Intl.RelativeTimeFormat(undefined, { numeric: 'auto' }) : null;
  shout.fmt = {
    time: function (ms) { return new Date(ms).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }); },
    date: function (ms) { return new Date(ms).toLocaleDateString([], { weekday: 'short', day: 'numeric', month: 'short' }); },
    day: function (ms) { return new Date(ms).toLocaleDateString([], { day: 'numeric', month: 'short' }); },
    relative: function (ms) {
      var d = ms - Date.now(), a = Math.abs(d);
      if (!rtf) return new Date(ms).toLocaleString();
      if (a < 60000) return d < 0 ? 'just now' : 'in a moment';
      if (a < 3600000) return rtf.format(Math.round(d / 60000), 'minute');
      if (a < 86400000) return rtf.format(Math.round(d / 3600000), 'hour');
      if (a < 14 * 86400000) return rtf.format(Math.round(d / 86400000), 'day');
      return rtf.format(Math.round(d / (7 * 86400000)), 'week');
    },
  };

  connect();
})();
`;
