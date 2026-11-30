// MCP (Model Context Protocol) over Streamable HTTP with plain JSON responses.
// Every tool maps onto the same group routes the apps use, so an agent can do
// anything a person can, headlessly.

const TOOLS = [
  { name: 'list_groups', description: 'List the groups you are in, with their spaces and a one-line summary of each.', inputSchema: { type: 'object', properties: {} } },
  { name: 'list_spaces', description: 'List the spaces in a group, with each pinned app and its actions.', inputSchema: { type: 'object', properties: { group_id: { type: 'string' } }, required: ['group_id'] } },
  { name: 'read_messages', description: 'Read recent messages in a space (the lounge is a space too).', inputSchema: { type: 'object', properties: { group_id: { type: 'string' }, space_id: { type: 'string' }, limit: { type: 'integer', minimum: 1, maximum: 100 } }, required: ['group_id', 'space_id'] } },
  { name: 'send_message', description: 'Send a chat message to a space as yourself.', inputSchema: { type: 'object', properties: { group_id: { type: 'string' }, space_id: { type: 'string' }, text: { type: 'string' } }, required: ['group_id', 'space_id', 'text'] } },
  { name: 'get_app', description: "Get a space's app: its actions (with JSON Schemas for params) and current state.", inputSchema: { type: 'object', properties: { group_id: { type: 'string' }, space_id: { type: 'string' } }, required: ['group_id', 'space_id'] } },
  { name: 'run_action', description: "Run one of a space's app actions with params matching its schema (see get_app).", inputSchema: { type: 'object', properties: { group_id: { type: 'string' }, space_id: { type: 'string' }, action: { type: 'string' }, params: { type: 'object' } }, required: ['group_id', 'space_id', 'action'] } },
  { name: 'build_app', description: 'Ask Shout to build a new mini-app (or change an existing space\'s app when space_id is given). Returns a draft to review; nothing changes until publish_app. Takes up to two minutes.', inputSchema: { type: 'object', properties: { group_id: { type: 'string' }, prompt: { type: 'string' }, space_id: { type: 'string' } }, required: ['group_id', 'prompt'] } },
  { name: 'publish_app', description: 'Publish a draft: as a new space, or onto space_id to replace its app (state is kept).', inputSchema: { type: 'object', properties: { group_id: { type: 'string' }, draft_id: { type: 'string' }, space_id: { type: 'string' } }, required: ['group_id', 'draft_id'] } },
];

// call(gid, method, path, body) → parsed JSON or throws Error(message)
export async function handleMcp(request, { call, listGroups }) {
  let msg;
  try { msg = await request.json(); } catch { return rpcError(null, -32700, 'Parse error'); }
  if (Array.isArray(msg)) {
    const out = [];
    for (const m of msg) { const r = await one(m, { call, listGroups }); if (r) out.push(r); }
    return out.length ? new Response(JSON.stringify(out), { headers: { 'content-type': 'application/json' } }) : new Response(null, { status: 202 });
  }
  const r = await one(msg, { call, listGroups });
  return r ? new Response(JSON.stringify(r), { headers: { 'content-type': 'application/json' } }) : new Response(null, { status: 202 });
}

function rpcError(id, code, message) {
  return new Response(JSON.stringify({ jsonrpc: '2.0', id, error: { code, message } }), { headers: { 'content-type': 'application/json' } });
}

async function one(m, deps) {
  if (!m || m.jsonrpc !== '2.0') return { jsonrpc: '2.0', id: m?.id ?? null, error: { code: -32600, message: 'Invalid request' } };
  if (m.id === undefined || m.id === null) return null; // notification
  const ok = (result) => ({ jsonrpc: '2.0', id: m.id, result });
  switch (m.method) {
    case 'initialize':
      return ok({ protocolVersion: m.params?.protocolVersion || '2025-06-18', capabilities: { tools: { listChanged: false } }, serverInfo: { name: 'shout', version: '0.1.0' },
        instructions: 'Shout groups have a lounge chat and spaces; each space may pin a live app whose actions you can run. Start with list_groups.' });
    case 'ping': return ok({});
    case 'tools/list': return ok({ tools: TOOLS });
    case 'tools/call': {
      try {
        const data = await callTool(m.params?.name, m.params?.arguments || {}, deps);
        return ok({ content: [{ type: 'text', text: JSON.stringify(data, null, 1) }], structuredContent: data, isError: false });
      } catch (e) {
        return ok({ content: [{ type: 'text', text: `Error: ${e.message}` }], isError: true });
      }
    }
    default:
      return { jsonrpc: '2.0', id: m.id, error: { code: -32601, message: `Unknown method ${m.method}` } };
  }
}

async function callTool(name, a, { call, listGroups }) {
  const need = (k) => { if (!a[k]) throw new Error(`${k} is required`); return encodeURIComponent(a[k]); };
  switch (name) {
    case 'list_groups': return { groups: await listGroups() };
    case 'list_spaces': {
      const snap = await call(a.group_id, 'GET', `/api/groups/${need('group_id')}`);
      return { spaces: snap.spaces.map((s) => ({ id: s.id, kind: s.kind, name: s.name, emoji: s.emoji, summary: snap.states[s.id]?.summary || '', app: s.app ? { name: s.app.name, actions: s.app.tools.filter((t) => !t.system).map((t) => ({ name: t.name, title: t.title, description: t.description })) } : null })) };
    }
    case 'read_messages': {
      const r = await call(a.group_id, 'GET', `/api/groups/${need('group_id')}/spaces/${need('space_id')}/messages?limit=${Math.min(Number(a.limit) || 30, 100)}`);
      return r;
    }
    case 'send_message': return call(a.group_id, 'POST', `/api/groups/${need('group_id')}/spaces/${need('space_id')}/messages`, { text: a.text });
    case 'get_app': return call(a.group_id, 'GET', `/api/groups/${need('group_id')}/spaces/${need('space_id')}/tools`);
    case 'run_action': return call(a.group_id, 'POST', `/api/groups/${need('group_id')}/spaces/${need('space_id')}/act`, { action: a.action, params: a.params || {} });
    case 'build_app': return call(a.group_id, 'POST', `/api/groups/${need('group_id')}/drafts`, { prompt: a.prompt, spaceId: a.space_id });
    case 'publish_app': return call(a.group_id, 'POST', `/api/groups/${need('group_id')}/drafts/${need('draft_id')}/publish`, { spaceId: a.space_id });
    default: throw new Error(`Unknown tool ${name}`);
  }
}
