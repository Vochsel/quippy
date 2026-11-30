# Shout protocol (v1)

The contract between the Shout server, the iOS app, the Android app, the web client,
the mini-app SDK and headless agents. If code and this file disagree, fix one of them.

Shout is: **groups** you join → each group has a top-level chat (the **lounge**) →
**spaces** inside the group, each a chat with an optional **pinned app** (an HTML page
backed by shared, server-managed state and a list of **actions**). The same actions are
used by the HTML page, the native composer, the AI, and agents over HTTP/MCP.

All JSON. Times are milliseconds since the Unix epoch (UTC). IDs are opaque strings
(`u_…` users, `g_…` groups, `s_…` spaces, `m_…` messages, `d_…` drafts, `w_…` whispers).

## Base URL and auth

- Clients store a base URL (default set at build time; editable under Settings → Advanced),
  e.g. `https://shout.example.workers.dev` or `http://192.168.1.20:8787` for local dev.
- `POST /api/auth/register` returns a **token**. Send it on every request:
  `Authorization: Bearer <token>`. WebSockets take it as a query param `?token=`.
- Errors: non-2xx status with `{ "error": "Human readable message" }`.

## Objects

```ts
User        { id, name, avatarUrl: string|null, color: "#RRGGBB" }
Member      { id, name, avatarUrl, color, role: "owner"|"member", joinedAt }
Group       { id, name, emoji, inviteCode, tz /* IANA, e.g. "Australia/Sydney" */, createdAt }
GroupSummary{ id, name, emoji, inviteCode, memberCount,
              members: [{id,name,color,avatarUrl}],            // up to 8, for face piles
              spaces: [SpaceTile], lastMessage: {text, userName, at}|null,
              unread: number /* messages I haven't read, all spaces */ }
SpaceTile   { id, name, emoji, kind, appId: string|null, summary: string }
Space       { id, groupId, kind: "lounge"|"space", name, emoji,
              app: AppRef|null, createdBy, createdAt, archived: false }
AppRef      { id, name, emoji, version, description, source: "builtin"|"generated", tools: [Tool] }
Tool        { name, title, description, params /* JSON Schema object, see APPS.md */,
              icon: string|null, chip: boolean /* show as a quick chip */, system: boolean }
SpaceState  { state: any, version: number, summary: string, attention: [Attention] }
Attention   { groupId, spaceId, userId, text, due: number|null,
              actions: [{ name, params, label }],              // one-tap quick actions
              spaceName, spaceEmoji, groupName }               // for cards on Today
Message     { id, spaceId, seq, kind: "text"|"media"|"event"|"ai",
              userId: string|null, text: string, media: Media|null,
              createdAt, sharedBy: string|null /* for kind "ai" */,
              ref: string|null /* event rows in the lounge: the space they came from (tap to open) */ }
Media       { url, type: "image"|"video", mime, size, width?, height?, durationMs? }
Whisper     { id, spaceId, text, actions: [{ name, params, ok, error?, space }], createdAt }
Draft       { id, groupId, spaceId: string|null, name, emoji, description, tools: [Tool],
              playtest: { ok, moves, errors: [string] }, previewUrl, createdAt }
```

`kind: "event"` messages are one-line rows written by apps (e.g. "⛳ Round finished — Ben 34 pts").
Render them as small centred capsules, not bubbles. `kind: "ai"` messages are whispers a
user chose to share; show a "✦ Shout" label and "shared by <name>".

## REST

| Method & path | Body | Returns |
|---|---|---|
| `POST /api/auth/register` | `{name}` | `{token, user}` |
| `GET /api/me` | | `{user, groups: [GroupSummary]}` |
| `PATCH /api/me` | `{name?, avatarUrl?}` | `{user}` |
| `POST /api/me/devices` | `{platform: "ios"\|"android", token, env?: "sandbox"\|"production"}` | `{ok}` |
| `GET /api/home` | | `{attention: [Attention], groups: [GroupSummary]}` — attention is only items for *me*, across all my groups |
| `POST /api/groups` | `{name, emoji?, starters?: ["golf","weekly-video"]}` | `{group: GroupSummary}` |
| `POST /api/groups/join` | `{code}` | `{group: GroupSummary}` |
| `POST /api/groups/:gid/leave` | | `{ok}` — apps with `migrate()` drop the leaver |
| `DELETE /api/me/devices/:token` | | `{ok}` (sign-out / notifications off) |
| `GET /api/groups/:gid` | | `Snapshot` (same shape as the WS snapshot) |
| `PATCH /api/groups/:gid` | `{name?, emoji?, tz?}` | `{group}` |
| `POST /api/groups/:gid/spaces` | `{name?, emoji?, appId?}` — `appId` is a built-in id (`golf`, `weekly-video`) or a draft id (`d_…`); omit for a plain chat space | `{space}` |
| `PATCH /api/groups/:gid/spaces/:sid` | `{name?, emoji?, archived?}` | `{space}` |
| `GET /api/groups/:gid/spaces/:sid/messages?before=SEQ&limit=50` | | `{messages, hasMore}` (ascending by seq) |
| `POST /api/groups/:gid/spaces/:sid/messages` | `{text, media?}` | `{message}` |
| `GET /api/groups/:gid/spaces/:sid/state` | | `SpaceState` |
| `GET /api/groups/:gid/spaces/:sid/tools` | | `{tools: [Tool], state: SpaceState}` |
| `POST /api/groups/:gid/spaces/:sid/act` | `{action, params}` | `{ok: true, state: SpaceState}` or 400 `{error}` |
| `POST /api/groups/:gid/spaces/:sid/ask` | `{text}` | `{whisper: Whisper}` |
| `POST /api/groups/:gid/spaces/:sid/share` | `{whisperId}` | `{message}` (REST twin of the socket `share`) |
| `POST /api/groups/:gid/spaces/:sid/mute` | `{muted: bool}` | `{ok}` — no pushes from this space for me |
| `POST /api/groups/:gid/spaces/:sid/view` | `{theme?: "light"\|"dark", inset?: number}` | `{url, expiresAt}` — URL of the pinned page, carrying a short-lived token scoped to this space. Load it in a WebView. |
| `GET /api/apps` | | `{apps: [AppRef]}` built-in catalogue |
| `POST /api/groups/:gid/drafts` | `{prompt, spaceId?, theme?, inset?}` — `spaceId` = change that space's app; theme/inset shape `previewUrl` | `{draft: Draft}` (slow: 1–5 minutes; use a ≥ 330 s timeout) |
| `GET /api/groups/:gid/drafts/:did` | | `{draft}` |
| `POST /api/groups/:gid/drafts/:did/publish` | `{spaceId?, name?, emoji?}` | `{space}` (new space, or updated app on `spaceId`) |
| `POST /api/media?group=:gid` | raw bytes, `Content-Type: image/jpeg` etc. Max 100 MB | `{url, type, mime, size}` |
| `GET /media/:key` | | the file; supports `Range` |
| `POST /mcp` | MCP JSON-RPC (Streamable HTTP, JSON responses) | see "Agents" |
| `GET /j/:code` | | web landing page for an invite (opens the app or the web client) |
| `GET /` | | web client |

Media URLs returned by the server are absolute.

## WebSocket (live group connection)

`GET /ws?group=<gid>&token=<token>` → upgrade. One socket per open group.
(The pinned page's SDK uses `?group=<gid>&view=<viewToken>`, which is limited to one space.)

On connect the server sends a **snapshot**:

```ts
{ t: "snapshot",
  group: Group, me: User, members: [Member], online: [userId],
  spaces: [Space],
  states: { [spaceId]: SpaceState },
  messages: { [spaceId]: [Message] },        // last 40 per space, ascending
  reads: { [spaceId]: seq } }                // my last-read seq per space
```

Client → server (every request may carry `clientId`; the server answers with `ack`):

```ts
{ t: "send",    spaceId, text, media?, clientId }
{ t: "act",     spaceId, action, params, clientId }      // ack.result = SpaceState
{ t: "ask",     spaceId, text, clientId }                // ack.result = Whisper (private)
{ t: "share",   whisperId, clientId }                    // posts the whisper as kind "ai"
{ t: "history", spaceId, before, limit?, clientId }      // ack.result = {messages, hasMore}
{ t: "read",    spaceId, seq }
{ t: "typing",  spaceId }
{ t: "ping" }
```

Server → client:

```ts
{ t: "ack", clientId, ok: true, result? } | { t: "ack", clientId, ok: false, error }
{ t: "message",  message: Message }
{ t: "state",    spaceId, state: SpaceState, by: userId|null, action: string }
{ t: "space",    space: Space }               // created or changed (incl. new app version)
{ t: "members",  members: [Member] }
{ t: "presence", online: [userId] }
{ t: "typing",   spaceId, userId }
{ t: "group",    group: Group }
{ t: "pong" }
```

Clients reconnect with backoff (1 s → 30 s) and replace local state with the new snapshot,
merging messages by `id`. Send `ping` every 25 s.

## Push notifications

Register with `POST /api/me/devices`. The server sends:
- a message notification to members who are not connected to the group (title: group or
  space name, body: "Ben: text"), threaded per space;
- app notifications from `ctx.notify` (e.g. "🎥 Your video's due Sunday 6pm").

Payload (both platforms) carries `gid` and `sid` so a tap opens that space.
APNs: `{aps:{alert:{title,body}, sound:"default", "thread-id": sid}, gid, sid}`.
FCM: `notification {title, body}` + `data {gid, sid}`.

## Agents (headless use)

Everything a person can do in a space is an action, so an agent needs nothing else.

**HTTP:** `GET …/spaces/:sid/tools` gives the tool list with JSON Schemas;
`POST …/spaces/:sid/act` runs one; `GET …/messages` / `POST …/messages` read and write chat.

**MCP:** `POST /mcp` with `Authorization: Bearer <token>`, JSON-RPC 2.0, methods
`initialize`, `tools/list`, `tools/call`. Tools:

| Tool | Arguments |
|---|---|
| `list_groups` | — |
| `list_spaces` | `group_id` |
| `read_messages` | `group_id`, `space_id`, `limit?` |
| `send_message` | `group_id`, `space_id`, `text` |
| `get_app` | `group_id`, `space_id` → app tools (with schemas) + current state |
| `run_action` | `group_id`, `space_id`, `action`, `params` |
| `build_app` | `group_id`, `prompt`, `space_id?` → a Draft |
| `publish_app` | `group_id`, `draft_id`, `space_id?` |

Claude Code: `claude mcp add --transport http shout <BASE>/mcp --header "Authorization: Bearer <token>"`.
