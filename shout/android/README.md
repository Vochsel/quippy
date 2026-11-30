# Shout for Android

Native Android client for Shout: groups with a lounge chat, plus spaces (a chat with a live
HTML mini-app pinned on top). Kotlin, Jetpack Compose and Material 3, single activity.

It implements the contract in `../docs`:

- `PROTOCOL.md` for REST, the live WebSocket and push
- `APPS.md` for the pinned-page WebView bridge and the params JSON Schema rendered as native forms
- `DESIGN.md` for every screen and the visual tokens
- `AGENT.md` for the group agent: agent rows, cards with buttons, reactions, `@` mentions,
  agent settings (vault, scheduled tasks, activity, memory), template remixes and app source

## Build

You need JDK 17+ (21 works) and the Android SDK with `platforms;android-35` and `build-tools;35.0.0`.

```sh
cd shout/android
echo "sdk.dir=/path/to/Android/sdk" > local.properties   # or set ANDROID_HOME
./gradlew assembleDebug
```

The APK is written to `app/build/outputs/apk/debug/app-debug.apk`.

`./gradlew assembleRelease` also works. It's signed with the debug key so you can sideload it
(this is a test build).

To bake in a different default server, set it at build time:

```sh
./gradlew assembleDebug -Pshout.baseUrl=http://192.168.1.20:8787
```

The default is `http://10.0.2.2:8787`, which is your computer as seen from the Android emulator.

## Install on a phone

**USB (adb):** turn on Developer options and USB debugging on the phone, plug it in, then run:

```sh
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

**Sideload:** copy `app-debug.apk` to the phone (email, Drive, a USB cable) and open it.
Allow "Install unknown apps" for whichever app you opened it from.

Minimum Android version: 8.0 (API 26).

## Point it at your server

1. Run the server (see `../server`). On your LAN it prints something like
   `phones on your wifi: http://192.168.1.20:8787`.
2. In the app:
   - **First launch:** tap **Server** at the bottom of the Welcome screen.
   - **Later:** go to the avatar (top right of Today) → **Profile & settings** → **Server**.
3. Enter the base URL, tap **Test**, then **Save**.

Plain `http://` is allowed in this test build (see `app/src/main/res/xml/network_security_config.xml`).

The token you get when you sign up belongs to that server. If you switch servers, sign out and
sign up again. There's no account recovery: signing out forgets you.

## Push notifications (optional)

The app builds and runs without Firebase. Live updates, the in-app socket and Today's refreshes all
work without it, but there are no background pushes.

To turn on Firebase Cloud Messaging:

1. In the [Firebase console](https://console.firebase.google.com/), create a project and add an
   Android app with package name `com.example.shout`.
2. Download `google-services.json` and put it at `app/google-services.json`. It's git-ignored.
3. Rebuild. Gradle sees the file and then:
   - applies the `com.google.gms.google-services` plugin
   - adds `firebase-messaging`
   - compiles `src/fcm` instead of the no-op `src/nofcm`
   - enables `ShoutMessagingService`

   The app then registers its token with `POST /api/me/devices` (`platform: "android"`).
4. On the server, set:
   - `FCM_PROJECT_ID`: your Firebase project id
   - `FCM_SERVICE_ACCOUNT`: the service-account JSON from Project settings → Service accounts →
     Generate new private key. Pass the JSON contents as the variable's value.

Tapping a notification opens that space (the payload carries `gid` and `sid`). On Android 13+ the
app asks for the notification permission once, the first time Today opens. You can turn
notifications off in Profile & settings.

## Deep links

| Link | Opens |
|---|---|
| `shout://join/<CODE>` | Join prompt for that invite code |
| `https://<any host>/j/<CODE>` (and `http://`) | Same, from the server's invite page (no App Links verification) |
| `shout://space/<gid>/<sid>` | That space |

Try one with:

```sh
adb shell am start -a android.intent.action.VIEW -d "shout://join/ABC123"
```

## Code layout

```
app/src/main/java/com/example/shout/
  ShoutApp.kt, MainActivity.kt   app container (manual DI), deep-link and notification intents
  data/        models (kotlinx.serialization), SessionStore (DataStore), ShoutApi (OkHttp REST),
               GroupConnection (one WebSocket per open group), GroupHub (ref-counted sockets)
  push/        notification channel and helper. FCM lives in src/fcm, the stub in src/nofcm
  ui/theme/    DESIGN.md tokens, light and dark
  ui/components/  avatars, face piles, cards, buttons, toast, server dialog
  ui/welcome/  onboarding: register, create or join, invite card
  ui/today/    attention cards with quick actions, group cards
  ui/group/    lounge with the live space rail, group info
  ui/space/    pinned WebView (file chooser, JS bridge), three-detent chat sheet, space info
  ui/chat/     transcript, composer, ✦ private ask, chips, / commands, @ mentions, whisper card,
               agent rows, cards and buttons, reactions (AgentParts.kt)
  ui/actions/  action form generated from a tool's JSON Schema
  ui/builder/  New space / Change this app: templates (as-is or remixed), build with progress, preview, publish
  ui/agent/    "Use with an agent" (MCP endpoint, token, tool schemas) and the group agent's settings
  ui/profile/  name, colour, notifications, server, sign out
  ui/media/    full-screen image (pinch to zoom) and ExoPlayer video
  util/        time formatting, haptics, sharing, media upload, JSON helpers
```

## Notes

- **Live updates.** The app keeps one WebSocket per open group:
  - It reconnects with backoff from 1 to 30 s.
  - It sends `{"t":"ping"}` every 25 s.
  - Each new snapshot replaces local state, and messages are merged by id.
  - If the socket is down, actions, messages, asks and history fall back to REST.
- **The pinned page.** It loads the URL from `POST …/spaces/:sid/view`, with the system `theme` and
  `inset` set to the chat sheet's peek height in dp (which is CSS px in the WebView). It reloads
  whenever the app's version changes. `window.ShoutAndroid.postMessage` handles `haptic` and
  `openChat`.
- **The group agent (AGENT.md).** Every v2 field is optional, so older servers still work: no
  `agent` in the snapshot means no `@` suggestion for it, and agent endpoints that 404 show a
  friendly "this server doesn't have … yet". A `message` event whose id is already known replaces
  that message, which is how cards change status and reactions update. Reactions are toggled
  optimistically and fall back to REST when the socket is down; card buttons are only enabled
  while the card is pending (or has no status). Vault values are write-only: the "Add a secret"
  field is masked, kept out of saved state, and never shown again.
- **App builds are slow.** Building an app with AI takes a few minutes. The request is allowed
  up to about 6 minutes, and the builder sheet stays open (it can't be swiped away) until the build
  finishes or you cancel it.
