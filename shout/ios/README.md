# Shout for iOS

Native SwiftUI client for Shout (groups → lounge + spaces with a pinned live mini-app, and a
per-group AI agent). The contract is `../docs/PROTOCOL.md`, `../docs/AGENT.md`, `../docs/APPS.md`
and `../docs/DESIGN.md`.

- Swift 5 language mode, SwiftUI + Observation, **iOS 17+**, iPhone.
- No third-party packages. URLSession for REST, `URLSessionWebSocketTask` for the live socket,
  Keychain for the token, UserDefaults for the server URL, WKWebView for pinned pages.

## Open and run

1. **Xcode 16 or newer** (the project uses folder-synchronized groups, `objectVersion = 77`:
   every file under `Shout/` is compiled automatically — just add files to the folder).
   Older Xcode? Use the XcodeGen fallback: `brew install xcodegen && xcodegen generate`
   (this replaces `Shout.xcodeproj`).
2. Open `Shout.xcodeproj`, select the **Shout** target → **Signing & Capabilities** → pick your **Team**.
   If `com.example.shout` is taken, change the bundle id to something you own (e.g.
   `com.yourname.shout`) — and use the same value for `APNS_TOPIC` below.
3. Start the server (`cd ../server && npm run dev` → `http://localhost:8787`).
4. Run.
   - **Simulator:** the default server URL `http://localhost:8787` works as-is.
   - **Device:** enable Developer Mode on the phone (Settings → Privacy & Security), pick it as the run
     destination, then on the Welcome screen tap **Server: …** (or later Profile → Server) and enter your
     Mac's LAN address, e.g. `http://192.168.1.20:8787`. Allow the *Local Network* prompt.
     The phone and the Mac must be on the same Wi-Fi.

### Server URL & ATS

The base URL is stored in UserDefaults (default `http://localhost:8787`) and is editable in
**Settings → Server** with a **Test** button. Switching servers signs you out (tokens belong to one server).
App Transport Security allows plain `http://` only for local networking (`NSAllowsLocalNetworking`:
localhost, `*.local`, LAN IPs). Anything on the internet must be `https://` — e.g. the Cloudflare Worker URL.

## Deep links

| Link | Opens |
|---|---|
| `shout://join/<CODE>` | Join flow with the code filled in (or the onboarding join step if you're new) |
| `shout://space/<gid>/<sid>` | That space |
| `https://<host>/j/<CODE>` | Same as `shout://join` — once universal links are set up (below) |

The server's `/j/<CODE>` landing page already links to `shout://join/<CODE>`.

**Universal links (optional):** in `Shout/Shout.entitlements` uncomment the
`com.apple.developer.associated-domains` block and set `applinks:<your host>`, enable *Associated Domains* on
the App ID, and serve `/.well-known/apple-app-site-association` from the server with
`{"applinks":{"details":[{"appIDs":["<TEAMID>.com.example.shout"],"components":[{"/":"/j/*"}]}]}}`.

## Push notifications

The app asks for permission after onboarding, registers with APNs and posts the hex token to
`POST /api/me/devices` with `env: "sandbox"` in **Debug** builds and `"production"` in **Release**
(TestFlight / App Store). Tapping a notification with `gid`/`sid` opens that space; banners for the space
you're looking at (or spaces you've muted) are suppressed in the foreground.

1. Apple Developer → **Certificates, IDs & Profiles → Keys → +** → enable **Apple Push Notifications service
   (APNs)** → download the `.p8` (you only get one download). Note the **Key ID** and your **Team ID**.
2. The App ID needs the **Push Notifications** capability. Xcode's automatic signing adds it because
   `Shout.entitlements` contains `aps-environment` (Xcode switches it to `production` when you archive for
   distribution).
3. Give the server these environment variables (Worker: `npx wrangler secret put …`; Node: env/`.env`):

   | Variable | Value |
   |---|---|
   | `APNS_KEY_ID` | the key's 10-character Key ID |
   | `APNS_TEAM_ID` | your 10-character Team ID |
   | `APNS_PRIVATE_KEY` | the whole `.p8` file contents (real newlines or `\n`-escaped both work) |
   | `APNS_TOPIC` | the app's bundle id, e.g. `com.example.shout` |

4. Run on a **real device** (or a Simulator on Apple silicon, which can receive remote pushes in Xcode 14+).
   Messages push to members who aren't connected to the group — background the app or lock the phone to test.
   To test tap handling without a server, drag a file like this onto the Simulator:
   `{"Simulator Target Bundle":"com.example.shout","aps":{"alert":{"title":"The Boys","body":"Sam: lol"}},"gid":"g_…","sid":"s_…"}`

## TestFlight

1. Set the version/build in the target (**General → Identity**); bump the build number for every upload.
2. Pick **Any iOS Device (arm64)** → **Product → Archive** → Organizer → **Distribute App → App Store Connect**.
   Create the app record in App Store Connect first (same bundle id).
3. Export compliance is pre-answered (`ITSAppUsesNonExemptEncryption = NO` in `Shout/Info.plist`).
4. TestFlight builds are Release builds: they register for **production** APNs, so the server's APNs key works
   as-is (the same `.p8` key serves both environments).
5. Point testers at an `https://` server (ATS blocks plain http outside the local network).
6. The app icon is `Shout/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` (opaque, as App Store Connect requires).

## Layout

```
Shout/
  App/        ShoutApp (entry, deep links), AppDelegate (push), AppModel (session, Today data,
              navigation, live stores), PushManager, RootView
  Core/       JSONValue (+ order-preserving parser), JSONValueDecoder, Models, APIClient,
              LiveSocket (WebSocket: backoff 1→30 s, ping 25 s, acks), GroupStore (snapshot +
              live events, replace-by-id, optimistic sends/reactions, card presses, history paging),
              Mentions, Keychain, ServerConfig, DeepLink, Formatting
  Features/   Welcome (onboarding, create/join, invite card) · Today · Group (lounge + space rail,
              group info) · Space (pinned page + chat sheet, space info, app source) · Chat (messages,
              agent rows + cards + reactions, composer, @mentions, chips, / commands, media) ·
              ActionForm (JSON Schema → native form) · Whisper · Builder (new space, templates and
              remixes, change this app) · Agent (agent settings: vault, scheduled, activity, memory;
              "use with an agent" MCP info) · Profile (settings, server URL)
  UI/         Theme (DESIGN.md tokens, light/dark), components, haptics, toasts
  Web/        ShoutWebView (WKWebView + `shout` bridge + JS dialogs), SpacePageView (view URL lifecycle)
```

### Notes for contributors

- Responses are parsed with `JSONParser` and decoded with `JSONValueDecoder`, which keep JSON object key
  order — action forms render params in the order the app author wrote them. Decoding is lenient
  (missing optional fields fall back to defaults) so a slightly newer server doesn't break the app.
- Chat actions go over the socket when it's live (acks by `clientId`) and fall back to REST otherwise.
  That includes AGENT.md's `react` and `press`.
- A `message` event whose id is already in the chat **replaces** that message (agent cards change
  status, computer cards add steps, reactions change). Agent fields (`agent`, `card`, `buttons`,
  `reactions`, the snapshot's `agent`) are optional, so older servers keep working.
- The pinned page gets `theme` (current colour scheme) and `inset` (peek height + home-indicator area) and is
  reloaded when the space's app version changes, the colour scheme changes, or its view token expires.
- `Core/` deliberately avoids UIKit/SwiftUI (except `Keychain`), so it can be type-checked and tested
  with a plain Swift toolchain.
