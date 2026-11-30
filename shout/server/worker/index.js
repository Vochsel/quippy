// Cloudflare runtime: a front Worker + one Durable Object per group (GroupDO)
// + one directory Durable Object (DirectoryDO), media in R2, the web client as
// static assets. Same core as the Node server.
import { DurableObject } from 'cloudflare:workers';
import { newQuickJSWASMModuleFromVariant, newVariant } from 'quickjs-emscripten-core';
import RELEASE_SYNC from '@jitl/quickjs-wasmfile-release-sync';
import wasmModule from './quickjs.wasm';

import { buildConfig } from '../core/config.js';
import { doSql, GroupStore } from '../core/store.js';
import { Directory } from '../core/directory.js';
import { GroupEngine } from '../core/group.js';
import { handleGroupRequest } from '../core/group-routes.js';
import { createApi } from '../core/api.js';
import { Sandbox } from '../core/sandbox.js';
import { LLM } from '../core/llm.js';
import { createAI } from '../core/ai.js';
import { createPusher } from '../core/push.js';
import { browserRenderingComputer } from './computer.js';
import { rid, b64url, b64urlDecode, utf8, err } from '../core/util.js';

const sandbox = new Sandbox(() => newQuickJSWASMModuleFromVariant(newVariant(RELEASE_SYNC, { wasmModule })));

const encodeId = (id) => b64url(utf8(JSON.stringify(id)));
const decodeId = (s) => { try { return JSON.parse(new TextDecoder().decode(b64urlDecode(s))); } catch { return { user: null, view: null, origin: '' }; } };

function directoryStub(env) {
  return env.DIRECTORY.get(env.DIRECTORY.idFromName('directory'));
}

function groupStub(env, gid) {
  return env.GROUPS.get(env.GROUPS.idFromName(gid));
}

function r2Media(bucket) {
  return {
    async put(key, body, contentType, size) {
      const obj = await bucket.put(key, body, { httpMetadata: { contentType } });
      return { size: obj?.size ?? size };
    },
    async get(key, range) {
      const headers = new Headers();
      if (range) headers.set('range', range);
      const obj = await bucket.get(key, range ? { range: headers } : undefined);
      if (!obj) return null;
      const h = new Headers();
      obj.writeHttpMetadata(h);
      h.set('accept-ranges', 'bytes');
      h.set('cache-control', 'public, max-age=31536000, immutable');
      if (range && obj.range) {
        const start = obj.range.offset ?? 0;
        const len = obj.range.length ?? obj.size - start;
        h.set('content-range', `bytes ${start}-${start + len - 1}/${obj.size}`);
        h.set('content-length', String(len));
        return new Response(obj.body, { status: 206, headers: h });
      }
      h.set('content-length', String(obj.size));
      return new Response(obj.body, { headers: h });
    },
  };
}

export default {
  async fetch(request, env) {
    await sandbox.ready();
    const config = buildConfig(env);
    const api = createApi({
      config, sandbox,
      directory: directoryStub(env),
      groups: {
        fetch(gid, req, identity) {
          const headers = new Headers(req.headers);
          headers.set('x-shout-gid', gid);
          headers.set('x-shout-id', encodeId(identity));
          return groupStub(env, gid).fetch(new Request(req.url, { method: req.method, headers, body: req.body, duplex: 'half' }));
        },
      },
      media: r2Media(env.MEDIA),
      staticFile: env.ASSETS ? (path) => env.ASSETS.fetch(new Request(new URL(path, request.url))).then((r) => (r.status === 404 ? null : r)) : null,
    });

    const url = new URL(request.url);
    if (url.pathname === '/ws') {
      if (request.headers.get('upgrade')?.toLowerCase() !== 'websocket') return err('Expected a WebSocket', 426);
      let auth;
      try { auth = await api.authorizeSocket(request); } catch (e) { return err(e.message, e.status || 401); }
      const headers = new Headers(request.headers);
      headers.set('x-shout-gid', auth.gid);
      headers.set('x-shout-id', encodeId({ user: auth.user, view: auth.view, origin: '' }));
      return groupStub(env, auth.gid).fetch(new Request(request.url, { method: 'GET', headers }));
    }
    return api.handle(request);
  },
};

export class GroupDO extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.config = buildConfig(env);
    this.engine = null;
    this.conns = new Map(); // WebSocket -> conn
    this.llm = new LLM(this.config.llm);
    ctx.blockConcurrencyWhile(async () => {
      await sandbox.ready();
      const gid = await ctx.storage.get('gid');
      if (gid) this.#start(gid);
    });
  }

  #start(gid) {
    if (this.engine) return this.engine;
    const dir = directoryStub(this.env);
    this.engine = new GroupEngine({
      gid, sandbox, config: this.config,
      store: new GroupStore(doSql(this.ctx.storage.sql), gid),
      ai: createAI({ llm: this.llm, sandbox }),
      agentDeps: this.llm.available() ? {
        llm: this.llm,
        computer: this.config.computer.enabled ? browserRenderingComputer(this.env.BROWSER) : null,
        allowPrivateHosts: this.config.computer.allowPrivateHosts,
        saveMedia: async (bytes, type) => {
          const key = `${gid}/${crypto.randomUUID().replace(/-/g, '')}.${type === 'image/png' ? 'png' : 'jpg'}`;
          await this.env.MEDIA.put(key, bytes, { httpMetadata: { contentType: type } });
          return `${this.engine?.lastOrigin || this.config.publicUrl}/media/${key}`;
        },
      } : null,
      notify: (ids, payload) => dir.notify(ids, payload),
      setWake: (at) => { (at == null ? this.ctx.storage.deleteAlarm() : this.ctx.storage.setAlarm(at)).catch(() => {}); },
    });
    this.engine.load();
    // Sockets survive hibernation; re-attach them without re-sending snapshots.
    for (const ws of this.ctx.getWebSockets()) {
      const a = ws.deserializeAttachment();
      if (a) this.engine.connect(this.#conn(ws, a), { silent: true });
    }
    return this.engine;
  }

  #conn(ws, a) {
    let c = this.conns.get(ws);
    if (!c) {
      c = { id: a.id, userId: a.userId, viewSpaceId: a.viewSpaceId, send: (obj) => { try { ws.send(JSON.stringify(obj)); } catch { /* closed */ } } };
      this.conns.set(ws, c);
    }
    return c;
  }

  async fetch(request) {
    const gid = request.headers.get('x-shout-gid');
    if (!gid) return err('Missing group', 400);
    if (!this.engine) {
      await this.ctx.storage.put('gid', gid);
      this.#start(gid);
    }
    const id = decodeId(request.headers.get('x-shout-id') || '');
    if (request.headers.get('upgrade')?.toLowerCase() === 'websocket') {
      if (!this.engine.exists) return err('No such group', 404);
      if (!id.user || !this.engine.isMember(id.user.id)) return err("You're not in this group", 403);
      const pair = new WebSocketPair();
      const [client, server] = Object.values(pair);
      const a = { id: rid('c'), userId: id.user.id, viewSpaceId: id.view?.spaceId || null };
      this.ctx.acceptWebSocket(server);
      server.serializeAttachment(a);
      this.engine.connect(this.#conn(server, a));
      return new Response(null, { status: 101, webSocket: client });
    }
    return handleGroupRequest(this.engine, request, id);
  }

  async webSocketMessage(ws, data) {
    if (!this.engine) return;
    const a = ws.deserializeAttachment();
    if (!a) return;
    let msg;
    try { msg = JSON.parse(typeof data === 'string' ? data : new TextDecoder().decode(data)); } catch { return; }
    await this.engine.handle(this.#conn(ws, a), msg);
  }

  async webSocketClose(ws) {
    const c = this.conns.get(ws);
    if (c && this.engine) this.engine.disconnect(c);
    this.conns.delete(ws);
  }

  async webSocketError(ws) {
    return this.webSocketClose(ws);
  }

  async alarm() {
    if (!this.engine) {
      const gid = await this.ctx.storage.get('gid');
      if (!gid) return;
      this.#start(gid);
    }
    this.engine.runDue();
  }
}

// The directory, exposed over Durable Object RPC with the same method names
// the Node server calls in-process.
export class DirectoryDO extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.dir = new Directory(doSql(ctx.storage.sql), createPusher(buildConfig(env).push));
  }
  registerUser(a) { return this.dir.registerUser(a); }
  getUser(id) { return this.dir.getUser(id); }
  updateUser(id, a) { return this.dir.updateUser(id, a); }
  groupIdsFor(id) { return this.dir.groupIdsFor(id); }
  isMember(u, g) { return this.dir.isMember(u, g); }
  createGroup(a) { return this.dir.createGroup(a); }
  groupByCode(c) { return this.dir.groupByCode(c); }
  renameGroup(id, a) { return this.dir.renameGroup(id, a); }
  join(c, u) { return this.dir.join(c, u); }
  addDevice(u, a) { return this.dir.addDevice(u, a); }
  removeDevice(t) { return this.dir.removeDevice(t); }
  notify(ids, payload) { return this.dir.notify(ids, payload); }
  leave(u, g) { return this.dir.leave(u, g); }
}
