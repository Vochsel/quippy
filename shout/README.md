# Shout

Group chats where things get their own space. A group has a **lounge** (the normal
chat) and **spaces**: each one a chat with a live **pinned app** on top (golf
scorecard, weekly video rotation, anything the AI builds you). The AI whispers
privately and acts when asked; it never butts into the group.

```
shout/
  docs/        PROTOCOL.md (API contract), APPS.md (mini-app format + SDK),
               DESIGN.md (the interface), DEPLOY.md, TESTING_WITH_FRIENDS.md
  server/      Node dev server + Cloudflare Worker, same core
    core/      engine, sandbox (QuickJS/wasm), AI, MCP, push, routes
    apps/      built-in apps: golf/, weekly-video/ (logic.js + view.html)
    web/       web client
    test/      end-to-end tests (npm test)
  ios/         native iOS app (SwiftUI, no dependencies)
  android/     native Android app (Kotlin + Jetpack Compose)
```

## The idea in one paragraph

Every mini-app is two files: **logic** (state + actions, run on the server in a
sandbox) and **html** (the pinned page). The actions are the single source of truth:
they're what the page calls, what the native composer turns into chips, `/` commands
and forms, what the AI uses as tools, and what agents call over MCP. State is one
JSON value per space, synced live to everyone, so every app is real-time and
collaborative by default.

## Quick start

```bash
cd shout/server && npm install && npm test && npm run dev
```

Then open http://localhost:8787. For phones see `ios/README.md` and
`android/README.md`; for production see `docs/DEPLOY.md`; to run the golf and
video test with your mates see `docs/TESTING_WITH_FRIENDS.md`.
