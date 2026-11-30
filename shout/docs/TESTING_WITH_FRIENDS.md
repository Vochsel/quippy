# Testing with your friends: golf + weekly video

The goal is to learn, in about four weeks, whether a group keeps using this when
nobody's chasing them. Here's the setup and what to watch.

## 1. Put the server somewhere they can reach

Deploy to Cloudflare (see DEPLOY.md). Reminders and the video deadline need a
server that's always on, so don't run the test from your laptop.

## 2. Get the app onto phones

- **You (iPhone):** open `shout/ios/Shout.xcodeproj` in Xcode, set your team, set
  the server URL, and run it on your phone (see `shout/ios/README.md`).
- **iPhone friends:** TestFlight (needs an Apple Developer account). Internal testing
  covers up to 100 people with no review. Until then they can use the web version:
  open your server URL in Safari, then Share → Add to Home Screen.
- **Android friends:** send them the APK
  (`shout/android/app/build/outputs/apk/release/app-release.apk`), allow
  "install unknown apps" when asked, then set Settings → Server to your URL.

## 3. Make the group

1. In the app: **Create a group**, call it whatever the group chat is called, and
   turn on **⛳ Golf** and **🎥 Weekly video**.
2. Share the invite (the link opens a page with the code; the code also works typed
   into the app).
3. Group info → **Time zone**: it defaults to `Australia/Sydney`. Change it if you're
   in Brisbane, Adelaide or Perth.
4. In 🎥 Weekly video → Rotation settings: set the due day and time, the theme ("a day
   in your life"), and the order. People who join later are added at the end.

## 4. How it plays

- **Weekly video:** whoever's turn it is gets a private reminder 24 hours before the
  deadline. They record or pick a video in the pinned page and post it. The lounge
  gets one line ("🎥 Week 3 is up — Sam") and the next person is told they're up.
  Miss the deadline and it moves on. Skipping is one tap.
- **Golf:** anyone plans a round (day, time, course, note). Everyone gets an "are you
  in?" with one-tap answers on their Today screen, plus a reminder two days out to
  anyone who hasn't answered. On the day, start the round. Anyone can enter anyone's
  score hole by hole with the + and − buttons, or ask Shout ("put me down for a 5 on
  the 7th"). Finishing posts the winner to the lounge and updates the season ladder.
- **Ask Shout (✦):** private. It can answer from the chat and the app state, and do
  things for you. Only *Share to chat* makes it public.
- **Build something:** ＋ New space → describe it. It takes a few minutes. Try a
  footy-tipping comp or a trip kitty, so the group sees what "make an app for us"
  means.

## 4b. Meet the agent

- It's in every group as **✦ Shout** (rename it in Group info → ✦ Shout). Mention
  `@Shout` and it answers in the chat. In Helpful mode it also reacts now and then, and
  offers to help when you're planning something.
- Put logins and member numbers in **Group info → ✦ Shout → Vault**. It can type them into
  websites but nobody (it included) can read them back.
- Ask it to book something and it researches first (read-only), then posts an **Approve**
  card. Nothing is booked or bought until one of you taps Approve.
- "@Shout every Thursday at 6pm check tee times for Saturday" sets a standing job; see and
  cancel jobs under ✦ Shout → Scheduled.
- "@Shout add a skins game to the golf app" changes the app for everyone once someone taps
  Update. Golf and Weekly video are ordinary apps you can change like any other.
- Booking real courses depends on the course's website: some need logins, CAPTCHAs or card
  payments the agent can't do. Start with a site you've checked works, and remember tee-time
  bookings are real.

## 5. What to watch (the real test)

| Week | Healthy | Worry |
|---|---|---|
| 1 | Everyone joins; first video posted; a round gets planned | People join and never open it again |
| 2 | Week-2 video posted without you nagging | You're the one chasing |
| 3 | Someone other than you plans the round or enters scores | Only you touch the golf space |
| 4 | ≥ 70% of turns posted on time; someone builds or asks for a new space | Videos only arrive after the reminder, or not at all |

Things to note as you go: which notifications people mention (good or annoying),
whether anyone used ✦, whether anyone asked "can it do X?" (that's the builder's
moment), and whether the lounge stayed readable.

## Known limits of this test build

- No account recovery. If someone deletes the app or clears their browser, they
  rejoin as a new person.
- iOS push from the Cloudflare Worker hasn't been verified (see DEPLOY.md).
- Live location on the golf course was left out on purpose. It needs the screen on
  for four hours, and people tend to regret sharing location with friends. Ask Shout
  to build it if your group wants it.
- AI-built apps can only reach their own space's state, never the internet or other spaces.
