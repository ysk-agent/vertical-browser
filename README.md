# Vertical Browser (Flutter v0)

Android vertical-tab browser, Flutter v0. The Arc vertical-browser flow,
brought to Android as a phone-first browser.

Design: the mock `zong-xing-burauza-motuku-v2` (space) is the reference.
The sidebar is not resident — it opens only by tapping a floating pill,
as an overlay. Tabs are a dense vertical list (favicon + title + domain
+ state, about 12 rows per screen), not cards. A tab is main + subpages:
links stack inside the same tab, switched by the single bottom-centre
pill (long-press for a horizontal row of candidate chips, slide to
switch) and by the fixed bottom 3 slots (本体 / 子 / 履歴) — fixed
concepts (tab, subtabs, tabs history) so the user can predict what
comes next, not a same-level spread like a horizontal-tab browser.

Application ID: `dev.moriya.verticalbrowser` (new ID).

## Status

- v0.1.0: WebView browsing with warm-up at startup, floating pill +
  overlay sidebar with dense tab list, left-swipe close, main+subpage
  tabs with bottom pill, bottom 3 slots, left-edge pill long-press arc
  drawer for extension shortcuts (stub: reports the send), bottom-left
  search button with hold-for-voice modal (stub recognition),
  Project with references and goals, settings for tab-list length and
  row height. Workspace is a directory structure kept behind the UI;
  Tasks are also behind the UI; tabs are not inside a Task; the agent
  is an executor shown only as a display-only widget. No blue accent;
  neutral colours throughout.

## Structure

- Project holds references and goals. Workspace is a physical storage
  place (a directory) referable from multiple Projects, hidden from
  the frontend. Tasks are work units behind the UI.
- The browser must first work as an everyday browser — fast opening,
  stable tabs, history — with the Project/Workspace/Task + agent layer
  on top, never hindering normal browsing.

## Development

Flutter development uses the interactive GitHub Actions session in
`ysk-agent/android-ci` (`flutter-interactive-spike`): the runner joins
the tailnet, serves SSH, and keeps `flutter run` resident in tmux
against an emulator for hot reload. Formal CI in this repo
(`.github/workflows/build.yml`) runs analyze + tests and builds the
release APK. The VM runs `flutter analyze` / `flutter test` only;
Gradle builds never run on the VM.

Flutter is pinned to `3.50.1` in CI. WebView is warmed at startup
(a warm `WebViewController` is prepared at launch and handed to a tab
when it opens, so opening a tab never starts from a cold engine).

Signing: CI writes `android/key.properties` from repo secrets
(`SIGNING_KEYSTORE_B64`, `SIGNING_STORE_PASS`, `SIGNING_KEY_ALIAS`,
`SIGNING_KEY_PASS`) and signs both debug and release builds with the
pinned key. Without `key.properties`, local builds fall back to debug
keys.

Signing certificate SHA-256:
`49bbc072c075cbd051da8c3ab4cb526162257b5430bceaa531b0629a5e5191f5`
