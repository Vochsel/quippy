# Deploying Shout

Shout runs two ways from the same code (`shout/server/core`):

| | Node (`npm run dev`) | Cloudflare (`npm run cf:deploy`) |
|---|---|---|
| Good for | your laptop, same-Wi-Fi testing | the real thing: works anywhere, wakes up for reminders |
| Storage | `shout/server/data/` (SQLite + files) | Durable Objects (SQLite) + R2 |
| Live sockets | `ws` | Durable Object WebSockets (hibernating) |
| Reminders | timers in the process | Durable Object alarms |

The weekly video runs over days, so use Cloudflare for the friends test. Reminders
only fire while the Node server is running.

## Local

```bash
cd shout/server
npm install
AI_GATEWAY_API_KEY=... npm run dev
```

Open http://localhost:8787 (web client). Phones on the same Wi-Fi use the LAN address
it prints (set it in the app under Settings → Server). Tests: `npm test`.

## Cloudflare (Workers Paid plan)

```bash
cd shout/server
npm install
npx wrangler login
npx wrangler r2 bucket create shout-media
openssl rand -hex 32 | npx wrangler secret put SHOUT_SECRET
npx wrangler secret put AI_GATEWAY_API_KEY
npm run cf:deploy
```

It prints `https://shout.<your-account>.workers.dev`. Put that URL in the apps
(Settings → Server, or the default in the app config, see the iOS/Android READMEs).
For a custom domain add a `routes` entry in `wrangler.toml` and set `PUBLIC_URL`.

`SHOUT_SECRET` signs every login token: changing it signs everyone out, so set it once.

### AI

- `AI_GATEWAY_API_KEY` (Vercel AI Gateway) turns on whispers (`LLM_MODEL`, default
  `anthropic/claude-sonnet-5.5`) and the app builder (`LLM_SMART_MODEL`, default
  `anthropic/claude-fable-5.2`). A build takes 2–5 minutes and up to ~32k output tokens.
- Or point `LLM_BASE_URL` + `LLM_API_KEY` + `LLM_MODEL` at any OpenAI-compatible server.
- Without a key everything else works; whispers say AI is off and building is disabled.

### The group agent and its computer

Every group gets an agent (docs/AGENT.md) whenever an AI key is configured. Models:
`LLM_MODEL` (agent turns, default Sonnet 5.5), `LLM_FAST_MODEL` (reactions and offers,
default Haiku 5.5), `LLM_COMPUTER_MODEL` (drives the browser; defaults to `LLM_MODEL`),
`LLM_SMART_MODEL` (app building, default Fable 5.2).

**The computer** is a headless browser:
- **Cloudflare:** Browser Rendering, via the `[browser]` binding in `wrangler.toml` (needs
  `nodejs_compat`, which is set). Enable Browser Rendering on your account; it is billed per
  browser-hour. This path has not been run against the live service yet; if browsing fails,
  check `npx wrangler tail` for `computer failed:`.
- **Node:** Playwright (`npm i playwright && npx playwright install chromium`).
- `SHOUT_COMPUTER=off` disables it. The agent then says it has no browser.

**Safety, enforced in code rather than by the prompt:** in research mode every non-GET
request is blocked at the network layer. Act mode needs an approval a member tapped, works
only on that approval's host, and each approval can be used once and expires after 24 h.
Private addresses (localhost, 10.x, 192.168.x, 169.254.x …) are blocked by host name; on
Node, also run the server where the browser can't reach anything sensitive. Vault secrets
are AES-GCM encrypted with a key derived from `SHOUT_SECRET`. They're typed by placeholder
inside the browser and redacted from everything the model sees.

**Demo sites** (for showing the agent without touching a real business):

```bash
sudo DEMO_PORT=80 node shout/demo-sites/server.js
SHOUT_COMPUTER_HOST_MAP=moorepark.demo=127.0.0.1,fairwaythreads.demo=127.0.0.1 npm run dev
```

Then tell the agent where to book: `@Shout remember: tee times are at http://moorepark.demo`
(or set its memory in Group info → ✦ Shout).

### Push notifications

**iOS (APNs):** Apple Developer → Keys → new key with Apple Push Notifications → download the `.p8`.

```bash
npx wrangler secret put APNS_KEY_ID      # the key's ID
npx wrangler secret put APNS_TEAM_ID     # your team ID
npx wrangler secret put APNS_TOPIC       # the app's bundle id, e.g. com.example.shout
npx wrangler secret put APNS_PRIVATE_KEY < AuthKey_XXXX.p8
```

APNs only speaks HTTP/2. The Node server uses `node:http2`; the Worker uses `fetch`,
which has **not been verified** against APNs. If iOS pushes don't arrive from the
Worker, check `npx wrangler tail` for `APNs` errors.

**Android (FCM):** create a Firebase project, add an Android app with package
`com.example.shout`, download `google-services.json` into `shout/android/app/` and
rebuild (the app only includes Firebase when that file exists). Then create a service
account key (Project settings → Service accounts) and:

```bash
npx wrangler secret put FCM_PROJECT_ID
npx wrangler secret put FCM_SERVICE_ACCOUNT < service-account.json
```

### Costs to expect

- Whispers: a few cents per hundred asks on Sonnet.
- App builds: Fable writing a whole app is the expensive call (roughly a dollar or two per build at current list prices, more with a repair round).
- Pinned-app actions run in the QuickJS sandbox and cost nothing beyond Worker CPU.

## Operations

- `npx wrangler tail` streams logs.
- Each group is one Durable Object; data never mixes between groups.
- Media lives in R2 under `g_<group>/…` with unguessable names.
