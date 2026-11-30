# Shout interface

## The idea

Group chats are where friends live, but everything a group *does* — the golf round, whose
turn it is to post the video, the trip kitty — gets buried in scroll. And AI in group chats
talks too much. Shout's rules:

1. **Things get their own space.** A group has a lounge (the normal chat) and spaces. A
   space is a chat *plus a live page pinned on top*: the golf scorecard, the video
   rotation. The page is the hero; the chat slides up over it like a sheet.
2. **The lounge stays clean.** Spaces show up there as a rail of live tiles ("⛳ Sat 7:10 ·
   3 in", "🎥 Sam's turn · due Sun"), not as noise. Only milestones post into the lounge.
3. **The AI whispers.** You ask privately; it answers only you, and can act for you
   ("put me down for 5 on the 3rd"). It posts to the group only when a human taps
   *Share*. It never butts in.
4. **Actions are first-class.** Every app declares its actions once. They appear as chips
   above the composer, as `/` commands, as one-tap buttons on your Today screen, as the AI's
   tools, and as MCP tools for agents. One source, many doors.
5. **Your turn finds you.** Today shows only what *you* need to do, across all your groups,
   with buttons that do it right there. Reminders are private, to the one person concerned.
6. **Anyone can make a space.** Describe it; the AI builds a page and its actions; bots
   playtest it; you preview it; you publish it to the group.

## Screens

### 1. Welcome
- Big wordmark "Shout" (rounded, heavy) on the warm background, one line: *"Your groups,
  with a little AI that builds you things."*
- Field: "What do your mates call you?" → **Let's go** (registers).
- Small "Server" link at the bottom (Advanced: base URL).
- Then **Create a group** / **Join with a code** (6-char code, auto-uppercase, paste-friendly).
- Create: name + emoji, then *"Start with"* toggles: ⛳ Golf, 🎥 Weekly video (both on if the
  name contains nothing better to go on — just default both off and let the user tap).
  Then show the invite card: big code + Share button (share text includes `<BASE>/j/<CODE>`).

### 2. Today (home)
- Large title **Today**, avatar button top-right (profile & settings), `+` (new / join group).
- **Up to you** — horizontally paged cards from `GET /api/home` `attention`. Each card:
  space emoji in a soft circle, text ("Your video for The Boys is due Sun 6pm"), group ·
  space caption, due as relative time, and the item's quick actions as buttons
  (e.g. **I'm in** / **Out**). Tapping a quick action calls `act` on that space; tapping the
  card opens the space. Empty state: a calm "Nothing's on you. Nice."
- **Groups** — one card per group: emoji + name, face pile, last message preview
  ("Sam: who's driving?"), and a row of mini tiles for its spaces (emoji + summary, one line).
  Tap → Group.
- Pull to refresh; refresh on foreground and on push.

### 3. Group (the lounge)
- Nav title: emoji + group name; tap → Group info (members with presence dots, invite code
  + share, time zone, leave).
- **Rail** pinned under the nav bar: horizontally scrolling tiles, 148×84, radius 18,
  surface colour. Each: big emoji, name (semibold), summary (2 lines, muted, small), unread
  dot. When a tile's summary changes it pulses once (scale 1→1.04→1, accent border fade).
  Last tile: dashed-outline **＋ New space**.
- Below: the lounge chat (see Chat). Event rows from apps appear here only when an app
  calls `ctx.announce`; tapping one opens that space.

### 4. Space (page + chat)
- Nav bar: back, emoji + space name (tap → Space info), `…` menu:
  **Change this app ✦**, **Open in browser**, **Use with an agent**, **Mute**, **Rename**.
- The pinned page fills the screen below the nav bar (WebView of the view URL; reload when
  the app version changes; pass `theme` and `inset`).
- The chat is a **persistent bottom sheet** with three detents:
  - **peek** (~150 pt/dp): grabber, latest message as one line ("Sam: lol"), the action
    chips row, the composer. The page stays fully interactive above it.
  - **half**: messages + composer, page dimmed slightly but still visible.
  - **full**: the chat takes over.
  iOS: `.sheet` with `.presentationDetents([.height(150), .medium, .large])`,
  `.presentationBackgroundInteraction(.enabled(upThrough: .medium))`,
  `.interactiveDismissDisabled()`. Android: `BottomSheetScaffold` with a peek height.
- If the space has no app, show the chat full-screen (no sheet).
- The page's `shout.openChat()` raises the sheet to half.

### 5. Chat (lounge and spaces)
- Messages grouped by sender run; avatar (initials on member colour) on the first of a run;
  name label in member colour above others' runs; time on long-press / swipe.
- Mine: accent fill, white text, right. Others: surface, left. Radius 22, tail-less.
- **Event rows**: centred capsule, small, muted text on surface-2.
- **Shared AI rows**: left, "✦ Shout" label, a 1 pt gradient border (accent → amber),
  footer "shared by Ben".
- **Media**: images as rounded thumbnails (tap → full screen); videos with a play glyph
  (tap → native player).
- Day separators ("Today", "Sat 29 Nov"). Typing: "Sam is typing…" line.
- Load older messages when scrolled to top (`history`).
- **Composer**: `＋` (photo/video picker → upload → send media), text field, `✦` toggle,
  send. With ✦ on, the field tints (accent 8%) and the placeholder reads
  *"Ask Shout privately…"*; send becomes **Ask**.
- **Action chips** (spaces with an app): tools with `chip: true` (else the first three
  non-system tools), as capsules with icon + title. Tap: no params → run now (haptic +
  brief "✓ Done" toast); else open the **action form**.
- **`/` commands**: typing `/` first opens a list of the space's tools (in the lounge: every
  space's tools, grouped by space). Choose one → action form.
- **Action form** (sheet): title = tool title, description below; one control per param per
  APPS.md (member picker as avatar chips, media picker, date-time picker, stepper for
  integers with min/max, segmented control for enums ≤ 4 else menu, toggle for booleans);
  **Do it** button. Errors from the server show inline.

### 6. Whisper (private AI)
- After **Ask**, a card rises above the composer: "✦ Only you can see this". While waiting:
  shimmer + "Shout is thinking…". Then the reply text, and any actions it took as rows with
  ✓ or ✕ ("✓ Entered 5 on hole 3"). Buttons: **Share to chat**, **Dismiss**.
- Whispers are not stored for anyone else; they vanish on dismiss.

### 7. New space / Change this app (builder)
- Sheet titled **New space**. Section *Start with*: tiles **⛳ Golf**, **🎥 Weekly video**,
  **💬 Just chat**. Section *Or describe it*: big multiline field ("Footy tipping for the
  boys, $10 a week, ladder and a wooden spoon") + example chips (Footy tipping, Secret
  Santa, Trip planner + kitty, Who's driving). **Build it ✦**.
- Building: a vertical list of steps that tick over on a timer while waiting — *Designing
  the state → Writing the actions → Drawing the page → Bots are playtesting…* — with a
  gentle animated gradient.
- Result: emoji + name (editable), preview in a rounded card (WebView of `previewUrl`,
  ~60% height, interactive), **What it can do** (tool titles as chips), playtest badge
  ("✓ 40 bot moves, no crashes" or the errors), **Publish to <group>** and **Try again**.
- *Change this app* is the same sheet with the space's app as the starting point; publish
  updates the space in place (state is kept).

### 8. Use with an agent
- Shows the MCP endpoint `<BASE>/mcp`, your token (masked, Copy), the Claude Code command
  from PROTOCOL.md (Copy), and this space's tools with their schemas (expandable).

### 9. Profile & settings
- Name, colour swatch (from the server), notifications on/off, Server (base URL), Sign out
  (forget token — warn: there's no account recovery in this test build).

## Visual language

Warm, tactile, clubhouse. Cards over flat lists; generous padding; emoji as iconography.

| Token | Light | Dark |
|---|---|---|
| bg | `#F7F4EF` | `#12100E` |
| surface | `#FFFFFF` | `#1C1916` |
| surface-2 | `#EFEAE2` | `#26221E` |
| text | `#1B1712` | `#F4EFE8` |
| muted | `#7A7065` | `#A0968A` |
| border | `#E4DDD2` | `#2F2A25` |
| accent ("shout orange") | `#FF5A1F` | `#FF6A33` |
| accent-text | `#FFFFFF` | `#FFFFFF` |
| good | `#1E8E5A` | `#3DBE7E` |
| bad | `#D93B3B` | `#FF6B6B` |

- Radius: 18 cards/tiles, 22 bubbles, 12 inputs, capsules for chips.
- Type: iOS system font, `.rounded` design for titles and the wordmark; Android default
  sans, SemiBold titles. Sizes: large title 34, title 22, body 16/17, caption 13.
- Spacing scale 4 / 8 / 12 / 16 / 24 / 32.
- Haptics: light on chip tap, success on action success, error on rejection.
- Motion: tile pulse on summary change; sheet springs; whisper card slides up.
- Empty states are friendly one-liners, never blank.
