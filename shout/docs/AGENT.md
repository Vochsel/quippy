# The group agent (protocol v2)

Every group has **one agent**. It's a member of the chat with a name the group
chooses (default **Shout**), and it can use the group's apps, a sandboxed
**computer** (a headless browser), a **vault** of secrets it can use but never
read, and **scheduled tasks**. Anything with consequences (booking, buying,
submitting a form) needs a member to tap **Approve** in the chat first.

This file extends PROTOCOL.md. Clients must keep working when fields are absent.

## How it behaves

| Trigger | What the agent does |
|---|---|
| A message that addresses it: contains `@<name>` (case-insensitive) or starts with `<name>` / `hey <name>` | Runs a full turn and **answers in that chat**, publicly |
| Any other human message (mode `helpful` only) | May add **one emoji reaction**, and, rarely, post an **offer** with a button ("Want me to find tee times Saturday morning?") |
| Someone taps an offer's button | Runs a turn with the offer's task, on behalf of the person who tapped |
| ✦ private ask (`ask`) | Same agent, but the reply is a private whisper (unchanged from v1) |
| A scheduled task fires | Runs a turn with the task's instruction in the task's space |
| An approval is approved | Resumes and carries out exactly the approved plan |

Modes (group setting): `off` (no agent), `quiet` (only when addressed or asked
privately), `helpful` (default: also reactions and rare offers). Offers are capped
at about one per space every few hours; reactions at about one per four messages.

When the agent acts in an app it acts **on behalf of** the member who triggered
it (`via: "agent"`), so it can never do more than that member could.

## Messages

`Message.kind` gains `"agent"`: posted by the agent (`userId: null`, `agent: true`).
All messages may carry:

```ts
reactions?: { [emoji: string]: string[] }   // member ids, or "agent"
card?: {
  type: "approval" | "computer" | "task" | "result" | "offer",
  title: string,
  lines: string[],                          // short detail lines
  status?: "pending" | "approved" | "declined" | "expired" | "running" | "done" | "failed",
  image?: string,                           // screenshot / product image URL
  site?: string,                            // host the agent will act on (approvals, computer)
  by?: string,                              // member who approved / declined
}
buttons?: [{ id: string, label: string, style: "primary" | "default" | "danger" }]
```

- **A `message` event whose `id` already exists replaces that message.** Cards
  change status (approval → approved, computer → running → done) and reactions change
  this way. Clients must replace by id, not ignore duplicates.
- Buttons are only active while `card.status` is `"pending"` (or there's no card).
  An approval card has buttons `approve` / `decline`; an offer has one button.
- A `computer` card updates every step while the agent browses: `lines` is the
  step log, and `image` is the latest screenshot. Show the image as a thumbnail
  and open it full screen on tap.

## Socket additions

Client → server:
```ts
{ t: "react", spaceId, messageId, emoji, clientId }    // toggles my reaction
{ t: "press", spaceId, messageId, buttonId, clientId } // offer / approve / decline
```
Server → client:
```ts
{ t: "agent", agent: AgentInfo }   // name/mode changed, or busy status changed
```

The snapshot gains `agent: AgentInfo`:
```ts
AgentInfo { name, emoji, mode: "off" | "quiet" | "helpful",
            busy: { spaceId, text } | null }   // e.g. "browsing moorepark…" → show as a typing line
```

## REST additions

| Method & path | Body | Returns |
|---|---|---|
| `POST /api/groups/:gid/spaces/:sid/messages/:mid/react` | `{emoji}` | `{message}` |
| `POST /api/groups/:gid/spaces/:sid/messages/:mid/press` | `{buttonId}` | `{message}` |
| `GET /api/groups/:gid/agent` | | `{agent: AgentSettings}` |
| `PATCH /api/groups/:gid/agent` | `{name?, emoji?, mode?, allowedHosts?}` | `{agent}` |
| `GET /api/groups/:gid/secrets` | | `{secrets: [{name, description, createdBy, createdAt}]}` (never values) |
| `POST /api/groups/:gid/secrets` | `{name, value, description?}` | `{ok}` (name: `a-z0-9_`, value write-only) |
| `DELETE /api/groups/:gid/secrets/:name` | | `{ok}` |
| `GET /api/groups/:gid/agent/tasks` | | `{tasks: [Task]}` |
| `DELETE /api/groups/:gid/agent/tasks/:id` | | `{ok}` |
| `POST /api/groups/:gid/agent/tasks/:id/run` | | `{ok}` — run it now ("Run now" button) |
| `GET /api/groups/:gid/agent/activity` | | `{activity: [Run]}` newest first |

```ts
AgentSettings { name, emoji, mode, allowedHosts: string[], memory: string[] }
Task  { id, spaceId, prompt, schedule: { every: "hour"|"day"|"week"|"once", weekday?, hour?, minute?, at? },
        next: number, lastRun: number|null, createdBy }
Run   { id, at, spaceId, trigger, by, summary, steps: [{ tool, detail, ok }] }
```

`allowedHosts` empty = the computer may *read* any site; it may only *act* (submit,
book, buy) on the host named in an approved approval.

## Security model

- **Vault:** secrets are encrypted at rest (AES-GCM, key derived from `SHOUT_SECRET`
  and the group id). Values are never sent to any client or to the AI. The agent
  types them by placeholder (`{{secret:moorepark_member}}`), and the computer swaps
  in the value inside the browser. Values are redacted from anything the browser reads
  back. Every use is in the activity log.
- **Two computer modes:** *research* blocks every non-GET request at the network
  layer, so the agent can search and read but can't submit, book or pay. *Act* is
  only available with an approval a member granted, and only on that approval's host.
- **Approvals** come from a person tapping Approve. The agent can't approve its own
  request. Approvals bind to a plan and a site, and expire after 24 hours.
- **Pinned apps** stay sandboxed exactly as in v1 (no network, own space only).

## Templates and remixing (apps are just apps)

- `GET /api/apps` returns **templates** (Golf and Weekly video are templates, not
  special). A space created from a template gets its **own copy** of the code;
  "Change this app ✦" edits that copy.
- `POST /api/groups/:gid/drafts {prompt, templateId}` remixes a template into a new
  space ("Golf, but for tennis, with a $10 kitty").
- `GET /api/groups/:gid/spaces/:sid/source` → `{logic, html, version}`: the app's
  code, for transparency and for agents.
- `GET /api/groups/:gid/apps` → `{templates, group}`: templates plus apps this group has built (reusable; `POST …/spaces {copyFrom: spaceId}` copies one).

## Interface (all clients)

- **Agent rows:** avatar is ✦ on an orange→amber gradient, name label in accent
  colour. Plain text in a surface bubble with a 1 px gradient border.
- **Cards** sit inside the agent's bubble: a title, detail lines, a status pill
  (Pending / Approved by Ben / Declined / Running / Done / Failed), an optional image,
  and buttons in a row (primary = accent fill). Approval cards show the site with a 🔒
  ("Will act on moorepark.example").
- **Reactions:** small pills under the bubble ("⛳ 2"). Tap to toggle yours. Long-press
  a message (desktop: hover) to pick from 👍 ❤️ 😂 🔥 ⛳ 👏 🎉.
- **Busy line:** "✦ Shout is browsing moorepark…" where the typing line goes.
- **Mentions:** typing `@` suggests the agent first, then members.
- **Agent settings** (from Group info → "✦ <name>"): name + emoji; mode (Off / Quiet /
  Helpful); allowed sites; **Vault** (list of names, "Add a secret" with a secure field;
  values can never be viewed again); **Scheduled** (tasks with next run; Run now; swipe or tap to
  cancel); **Activity** (recent runs and their steps); **Memory** (notes the agent keeps).
- **Builder:** "Start from a template" lists templates; picking one with a description
  remixes it, and picking one with no description creates it as-is.
