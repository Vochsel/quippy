# Shout mini-apps

A mini-app is **two strings**:

1. **logic** — plain JavaScript that defines the app's initial state and its **actions**.
   It runs on the server in a sandbox (QuickJS in WebAssembly: no network, no clock
   except `ctx.now`, 100 ms and 16 MB per call). This file is the single source of truth
   for what the app can do: its actions become the HTML page's API, the native composer's
   chips and forms, the AI's tools and agents' MCP tools.
2. **html** — one self-contained HTML document: the pinned page. It talks to its state
   through `window.shout` (the SDK). It cannot reach the internet (strict CSP); it only
   sees its own space.

State is one JSON value per space, owned by the server, versioned, and pushed live to
everyone. Two people tapping at once is fine: actions run one at a time, in order.

## logic

```js
define({
  name: "Weekly Video", emoji: "🎥",
  description: "A rotating weekly video. Knows whose turn it is and reminds them.",

  initialState(ctx) {
    return { order: ctx.members.map((m) => m.id), turn: 0, week: 1, entries: [] };
  },

  actions: {
    post_video: {
      title: "Post my video",
      description: "Post this week's video. Only the person whose turn it is.",
      icon: "video", chip: true,
      params: {
        type: "object",
        properties: {
          url: { type: "string", format: "media-url", title: "Video" },
          caption: { type: "string", maxLength: 200, title: "Caption" },
        },
        required: ["url"],
      },
      run(state, params, ctx) {
        if (state.order[state.turn] !== ctx.actor.id) ctx.fail("It's not your turn yet");
        state.entries.push({ id: ctx.id("e"), week: state.week, userId: ctx.actor.id,
                             url: params.url, caption: params.caption || "", at: ctx.now });
        ctx.post(`🎥 ${ctx.actor.name} posted week ${state.week}`);
        // mutate and return nothing, or return a new state object
      },
    },
    remind: { system: true, title: "Remind", description: "Scheduled reminder", params: { type: "object", properties: {} },
      run(state, params, ctx) { ctx.notify([state.order[state.turn]], "🎥 Your video's due tomorrow"); } },
  },

  // One line for tiles, home and the lounge rail (≤ 60 chars).
  summary(state, ctx) { return `${ctx.memberName(state.order[state.turn])}'s turn`; },

  // Things a specific person should do. Shown privately on that person's home screen,
  // with optional one-tap actions.
  attention(state, ctx) {
    return [{ userId: state.order[state.turn], text: "Your video's due Sunday",
              due: null, actions: [] }];
  },

  // Optional: called after the app is replaced by a new version (with the old
  // state), and whenever people join or leave the group. Return the new state.
  migrate(state, ctx) { return state; },
});
```

### `ctx` (inside the sandbox)

| Member | Meaning |
|---|---|
| `ctx.actor` | `{id, name}` — who ran the action. `{id: "system", name: "Shout"}` for scheduled runs |
| `ctx.members` | `[{id, name}]` current group members |
| `ctx.now` | current time, ms |
| `ctx.tz`, `ctx.tzOffsetMinutes` | group time zone and its current UTC offset |
| `ctx.random()` | seeded random in [0, 1) |
| `ctx.id(prefix)` | unique id string |
| `ctx.memberName(id)` | display name, or "Someone" |
| `ctx.fail(message)` | reject the action with a user-facing message; state is unchanged |
| `ctx.notify(userIds \| "all", text)` | private push notification to those people |
| `ctx.post(text)` | one-line event row in this space's chat. Use for things worth a glance |
| `ctx.announce(text)` | event row in the group lounge. Rare: results, milestones |
| `ctx.schedule(atMs, action, params, key?)` | run a (usually `system`) action later; a repeated `key` replaces the earlier one |
| `ctx.cancel(key)` | cancel a scheduled run |
| `ctx.local(ms)` | `{year, month (1-12), day, weekday (0=Sun), hour, minute}` in the group's time zone |
| `ctx.at({weekday?, hour, minute}, afterMs?)` | next time (ms) matching that local weekday/time after `afterMs` (default now) |

Rules: actions must be deterministic given `ctx`; no `Date.now()` (use `ctx.now`); keep
state under 256 KB; `system: true` actions can only be run by the scheduler or the server.
`ctx.members` changes over time — handle people who join after the space was made
(the weekly-video app merges them into the rotation in `migrate`).

### Params: the JSON Schema subset

Native apps build forms from these, the server validates them, the AI fills them.

- Root is always `{type: "object", properties, required?}`.
- Property types: `string`, `number`, `integer`, `boolean`, `array` (of `string`/`number`/`integer` or `format: "member"`).
- Keywords: `title` (form label), `description` (help text), `enum` (+ optional `enumTitles`),
  `default`, `minimum`, `maximum`, `maxLength`, `minItems`, `maxItems`.
- `format`:
  - `"member"` — a member id; show a member picker. Defaults to me when omitted and not required.
  - `"media-url"` — a URL from `POST /api/media`; show a photo/video picker and upload.
  - `"date-time"` — a number (ms); show a date+time picker.
  - `"multiline"` — a long text area.
- A tool with no properties runs immediately on tap (no form).

## html (the pinned page)

The server serves the page at `/v/<gid>/<sid>?t=<viewToken>&theme=light|dark&inset=<px>`
and injects, at the top of `<head>`: a viewport meta tag, theme CSS variables, and
`<script src="/sdk.js">`. Write normal HTML/CSS/JS. No external scripts, fonts or images
(the CSP blocks them); inline everything, use emoji and CSS for visuals.

### `window.shout`

```js
await shout.ready;                 // resolves after the first snapshot
shout.state                        // current state (read-only; change it with act)
shout.version                      // increments on every change
shout.me                           // {id, name, color, avatarUrl}
shout.members                      // [{id, name, color, avatarUrl, role}]
shout.member(id)                   // one member (or a placeholder)
shout.space, shout.group           // {id, name, emoji, ...}
shout.tools                        // [Tool] — this app's actions
shout.subscribe((state, info) => {})  // called now and on every change; info = {by, action}
await shout.act("post_video", { url, caption })   // resolves with new state, rejects Error(message)
await shout.upload(file, (fraction) => {})          // → {url, type, mime, size}
shout.fmt.time(ms) / .date(ms) / .relative(ms) / .day(ms)
await shout.confirm("Finish the round?")            // in-page dialog → true/false (use instead of confirm())
shout.haptic("light" | "success" | "error")         // native hosts only; no-op on web
shout.openChat()                                    // ask the native host to raise the chat sheet
```

### Theme variables

`--bg --surface --surface-2 --text --muted --border --accent --accent-text --good --bad
--radius --font --inset` (`--inset` = height in px covered by the native chat sheet; add it
as bottom padding). Light/dark is chosen by the host via `?theme=`.

### Native host bridge (optional)

The SDK posts `{type: "haptic", style}` and `{type: "openChat"}` to
`window.webkit.messageHandlers.shout` (iOS) or `window.ShoutAndroid.postMessage(json)`
(Android) when present. Everything else goes straight to the server over the SDK's own
WebSocket, so the page behaves the same in a browser, an iOS WKWebView and an Android WebView.

## Building apps with AI

`POST /api/groups/:gid/drafts {prompt}` asks the model for `{name, emoji, description, logic, html}`,
then **bots playtest it**: the logic must load, every action's schema must be valid, and
bots make 40+ random moves as random members with generated params. Crashes (as opposed
to `ctx.fail` rejections) send the errors back to the model for one repair round. The draft
is previewable (`previewUrl`, sandbox state) and only becomes real on publish.
