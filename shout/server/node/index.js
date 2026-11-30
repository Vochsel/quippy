// Node runtime: local / LAN dev server. node:http + ws + node:sqlite + files on
// disk. Same core as the Cloudflare Worker.
//   npm run dev      → http://localhost:8787 (web client at /)
import http from 'node:http';
import http2 from 'node:http2';
import { DatabaseSync } from 'node:sqlite';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { mkdirSync, createReadStream, createWriteStream, statSync, existsSync, readFileSync, unlinkSync } from 'node:fs';
import { join, dirname, normalize, extname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { networkInterfaces } from 'node:os';
import { WebSocketServer } from 'ws';

import { buildConfig } from '../core/config.js';
import { nodeSql, GroupStore } from '../core/store.js';
import { Directory } from '../core/directory.js';
import { GroupEngine } from '../core/group.js';
import { handleGroupRequest } from '../core/group-routes.js';
import { createApi } from '../core/api.js';
import { Sandbox, nodeQuickJS } from '../core/sandbox.js';
import { LLM } from '../core/llm.js';
import { createAI } from '../core/ai.js';
import { createPusher } from '../core/push.js';
import { rid } from '../core/util.js';
import { playwrightComputer } from './computer.js';

const here = dirname(fileURLToPath(import.meta.url));
const WEB_DIR = join(here, '..', 'web');
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png', '.json': 'application/json', '.webmanifest': 'application/manifest+json' };
const MEDIA_TYPES = { jpg: 'image/jpeg', png: 'image/png', gif: 'image/gif', webp: 'image/webp', heic: 'image/heic', heif: 'image/heif', mp4: 'video/mp4', mov: 'video/quicktime', webm: 'video/webm', '3gp': 'video/3gpp', m4v: 'video/x-m4v' };

// APNs needs HTTP/2.
function createApnsTransport() {
  const sessions = new Map();
  return ({ host, path, headers, body }) => new Promise((resolve, reject) => {
    let s = sessions.get(host);
    if (!s || s.closed || s.destroyed) {
      s = http2.connect(`https://${host}`);
      s.on('error', () => sessions.delete(host));
      s.on('close', () => sessions.delete(host));
      sessions.set(host, s);
    }
    const req = s.request({ ':method': 'POST', ':path': path, ...headers });
    let status = 0;
    let data = '';
    req.on('response', (h) => { status = h[':status']; });
    req.on('data', (c) => { data += c; });
    req.on('end', () => resolve({ status, body: data }));
    req.on('error', reject);
    req.end(body);
  });
}

function mediaStore(dir, maxBytes) {
  mkdirSync(dir, { recursive: true });
  return {
    async put(key, body, type) {
      const file = join(dir, key);
      mkdirSync(dirname(file), { recursive: true });
      let size = 0;
      const counter = new TransformStream({
        transform(chunk, ctl) {
          size += chunk.byteLength;
          if (size > maxBytes) ctl.error(new Error('too big'));
          else ctl.enqueue(chunk);
        },
      });
      try {
        await pipeline(Readable.fromWeb(body.pipeThrough(counter)), createWriteStream(file));
      } catch (e) {
        try { unlinkSync(file); } catch { /* nothing to clean */ }
        throw e;
      }
      return { size };
    },
    async get(key, range) {
      const file = normalize(join(dir, key));
      if (!file.startsWith(dir) || !existsSync(file)) return null;
      const { size } = statSync(file);
      const type = MEDIA_TYPES[key.split('.').pop()] || 'application/octet-stream';
      const base = { 'content-type': type, 'accept-ranges': 'bytes', 'cache-control': 'public, max-age=31536000, immutable' };
      const m = range && /bytes=(\d*)-(\d*)/.exec(range);
      if (m) {
        let start = m[1] === '' ? size - Number(m[2]) : Number(m[1]);
        let end = m[1] !== '' && m[2] !== '' ? Number(m[2]) : size - 1;
        start = Math.max(0, start); end = Math.min(end, size - 1);
        if (start > end) return new Response(null, { status: 416, headers: { 'content-range': `bytes */${size}` } });
        return new Response(Readable.toWeb(createReadStream(file, { start, end })), { status: 206, headers: { ...base, 'content-range': `bytes ${start}-${end}/${size}`, 'content-length': String(end - start + 1) } });
      }
      return new Response(Readable.toWeb(createReadStream(file)), { headers: { ...base, 'content-length': String(size) } });
    },
  };
}

function staticFiles() {
  return (pathname) => {
    let p = pathname === '/' ? '/index.html' : pathname;
    const file = normalize(join(WEB_DIR, p));
    if (!file.startsWith(WEB_DIR) || !existsSync(file) || statSync(file).isDirectory()) return null;
    return new Response(readFileSync(file), { headers: { 'content-type': TYPES[extname(file)] || 'application/octet-stream', 'cache-control': 'no-cache' } });
  };
}

function toRequest(req) {
  const headers = new Headers();
  for (const [k, v] of Object.entries(req.headers)) {
    if (v === undefined) continue;
    if (Array.isArray(v)) for (const x of v) headers.append(k, x); else headers.set(k, v);
  }
  const hasBody = !['GET', 'HEAD'].includes(req.method);
  return new Request(`http://${req.headers.host || 'localhost'}${req.url}`, { method: req.method, headers, body: hasBody ? Readable.toWeb(req) : undefined, duplex: 'half' });
}

async function sendResponse(res, response) {
  const headers = {};
  response.headers.forEach((v, k) => { headers[k] = v; });
  res.writeHead(response.status, headers);
  if (!response.body) return res.end();
  await pipeline(Readable.fromWeb(response.body), res).catch(() => res.destroy());
}

export async function startServer({ port = 8787, host = '0.0.0.0', dataDir, env = process.env, quiet = false } = {}) {
  const config = buildConfig(env);
  const log = quiet ? { info() {}, warn() {}, error() {} } : console;
  const dir = dataDir || env.SHOUT_DATA_DIR || join(here, '..', 'data');
  mkdirSync(dir, { recursive: true });
  const db = new DatabaseSync(join(dir, 'shout.db'));
  db.exec('PRAGMA journal_mode = WAL');
  const sql = nodeSql(db);

  const sandbox = new Sandbox(nodeQuickJS);
  await sandbox.ready();
  const pusher = createPusher(config.push, { apnsTransport: createApnsTransport(), log });
  const directory = new Directory(sql, pusher);
  const llm = new LLM(config.llm);
  const ai = createAI({ llm, sandbox, log });

  const engines = new Map();
  const timers = new Map();
  const media = mediaStore(join(dir, 'media'), config.maxUploadBytes);
  const computer = config.computer.enabled ? playwrightComputer({ log, hostMap: config.computer.hostMap }) : null;
  function engineFor(gid) {
    let e = engines.get(gid);
    if (e) return e;
    e = new GroupEngine({
      gid, store: new GroupStore(sql, gid), sandbox, config, ai, log,
      agentDeps: llm.available() ? {
        llm, computer, allowPrivateHosts: config.computer.allowPrivateHosts,
        saveMedia: async (bytes, type) => {
          const key = `${gid}/${crypto.randomUUID().replace(/-/g, '')}.${type === 'image/png' ? 'png' : 'jpg'}`;
          await media.put(key, new Blob([bytes]).stream(), type);
          return `${e.lastOrigin || config.publicUrl || `http://localhost:${port}`}/media/${key}`;
        },
      } : null,
      notify: (ids, payload) => directory.notify(ids, payload),
      setWake: (at) => {
        clearTimeout(timers.get(gid));
        if (at == null) return;
        const ms = Math.min(Math.max(at - Date.now(), 0), 6 * 3600 * 1000);
        timers.set(gid, setTimeout(() => e.runDue(), ms));
      },
    });
    e.load();
    engines.set(gid, e);
    return e;
  }

  const api = createApi({
    config, directory, sandbox,
    groups: { fetch: (gid, request, identity) => handleGroupRequest(engineFor(gid), request, identity) },
    media,
    staticFile: staticFiles(),
  });

  const server = http.createServer(async (req, res) => {
    try {
      await sendResponse(res, await api.handle(toRequest(req)));
    } catch (e) {
      log.error(e);
      if (!res.headersSent) res.writeHead(500, { 'content-type': 'application/json' });
      res.end('{"error":"server error"}');
    }
  });

  const wss = new WebSocketServer({ noServer: true, maxPayload: 1024 * 1024 });
  server.on('upgrade', async (req, socket, head) => {
    const fail = (code, msg) => { socket.write(`HTTP/1.1 ${code} ${msg}\r\nConnection: close\r\n\r\n`); socket.destroy(); };
    if (!req.url.startsWith('/ws')) return fail(404, 'Not Found');
    let auth;
    try {
      auth = await api.authorizeSocket(toRequest(req));
    } catch (e) {
      return fail(e.status || 401, 'Unauthorized');
    }
    const engine = engineFor(auth.gid);
    if (!engine.exists) return fail(404, 'Not Found');
    if (!engine.isMember(auth.user.id)) return fail(403, 'Forbidden');
    wss.handleUpgrade(req, socket, head, (ws) => {
      const conn = {
        id: rid('c'), userId: auth.user.id, viewSpaceId: auth.view?.spaceId || null,
        send: (obj) => { if (ws.readyState === 1) ws.send(JSON.stringify(obj)); },
      };
      engine.connect(conn);
      let alive = true;
      ws.on('pong', () => { alive = true; });
      const beat = setInterval(() => { if (!alive) return ws.terminate(); alive = false; ws.ping(); }, 30000);
      ws.on('message', (data) => {
        let msg;
        try { msg = JSON.parse(String(data)); } catch { return; }
        engine.handle(conn, msg).catch((e) => log.warn(e));
      });
      ws.on('close', () => { clearInterval(beat); engine.disconnect(conn); });
    });
  });

  await new Promise((r) => server.listen(port, host, r));
  const actual = server.address().port;
  if (!quiet) {
    const lan = Object.values(networkInterfaces()).flat().filter((i) => i && i.family === 'IPv4' && !i.internal).map((i) => i.address);
    log.info(`Shout is up: http://localhost:${actual}${lan.length ? `  (phones on your wifi: ${lan.map((a) => `http://${a}:${actual}`).join(', ')})` : ''}`);
    log.info(`AI: ${llm.available() ? `${config.llm.model} (build: ${config.llm.smartModel || config.llm.model})` : 'off (set AI_GATEWAY_API_KEY or LLM_BASE_URL + LLM_MODEL)'}  ·  push: ${pusher.enabled ? 'on' : 'off'}`);
  }
  return {
    url: `http://localhost:${actual}`,
    port: actual,
    engines,
    directory,
    async close() {
      for (const t of timers.values()) clearTimeout(t);
      await computer?.shutdown?.();
      for (const c of wss.clients) c.terminate();
      await new Promise((r) => server.close(r));
      db.close();
    },
  };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  startServer({ port: Number(process.env.PORT) || 8787 }).catch((e) => { console.error(e); process.exit(1); });
}
