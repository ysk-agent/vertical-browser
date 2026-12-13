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
- v0.1.14: WebView moved out of Flutter's tree and hosted natively
  by MainActivity (transparent FlutterView, touch routing at
  ACTION_DOWN), so page frames go straight to SurfaceFlinger;
  webview_flutter and the warm pool are gone. The agent's `readPage`
  tool now reads through the native WebView.

## Structure

- Project holds references and goals. Workspace is a physical storage
  place (a directory) referable from multiple Projects, hidden from
  the frontend. Tasks are work units behind the UI.
- The browser must first work as an everyday browser — fast opening,
  stable tabs, history — with the Project/Workspace/Task + agent layer
  on top, never hindering normal browsing.
- Search button (bottom left) is smart search, not tab search: type a
  query and open a Google search in the WebView, as a subpage of the
  current tab. The sheet slides in from the left on an iOS-style
  spring (fast start, smooth settle) and focuses the field at once so
  the keyboard is already up. Mode switch: Google検索, or AI Mode
  (`google.com/search?q=...&udm=50`). Search history is append-only
  JSONL (`search_history.jsonl`, one object per line, per Project)
  and logged as `VB_SEARCH` lines for `adb logcat`. Note: Yosuke's message wrote
  "utm=50", but AI Mode is `udm=50` (`utm_*` is marketing tracking);
  `udm` is undocumented, so re-check it against a live result page
  if AI Mode ever stops opening.

## Development

Flutter development uses the interactive GitHub Actions session in
`ysk-agent/android-ci` (`flutter-interactive-spike`): the runner joins
the tailnet, serves SSH, and keeps `flutter run` resident in tmux
against an emulator for hot reload. Formal CI in this repo
(`.github/workflows/build.yml`) runs analyze + tests and builds the
release APK. The VM runs `flutter analyze` / `flutter test` only;
Gradle builds never run on the VM.

Flutter is pinned to `3.50.1` in CI. The WebView is natively hosted
since v0.1.14: MainActivity owns a single `android.webkit.WebView`
behind the transparent FlutterView (created warm at startup, reused
across tabs), so its frames go straight to SurfaceFlinger while
Flutter draws only its overlay UI. Dart drives it through the
`dev.moriya.verticalbrowser/native_webview` MethodChannel
(`lib/native_webview.dart`); touches are routed by MainActivity at
ACTION_DOWN from the overlay rects Dart reports.

The interactive-session emulator uses a moto g05 hardware profile
(6.67" 720x1604, ~264 dpi, 4 GB RAM, Android 15 / API 35) to match
Yosuke's real device (moto g05); see
`ysk-agent/android-ci/.github/workflows/flutter-interactive-spike.yml`
(AVD `moto-g05`, verified in the run by `adb shell wm size` /
`wm density` / `getprop`).

Signing: CI writes `android/key.properties` from repo secrets
(`SIGNING_KEYSTORE_B64`, `SIGNING_STORE_PASS`, `SIGNING_KEY_ALIAS`,
`SIGNING_KEY_PASS`) and signs both debug and release builds with the
pinned key. Without `key.properties`, local builds fall back to debug
keys.

Signing certificate SHA-256:
`39347ff964095a3e9ec14e02037c85dd4dbe979a1901b4ce5f7b45f09a47684d`

## Release

Releases are created by tagging only — never upload an APK by hand:

```
git tag v0.1.2
git push origin v0.1.2
```

Pushing a `v*` tag runs `.github/workflows/release.yml`, which builds
the release APK, verifies its SHA-256 and signer fingerprint (failing
the run on mismatch), and creates the GitHub Release with the asset
under the fixed name `vertical-browser.apk`. Apps Updater makes one
row per asset name, so the fixed name is what keeps the app to a
single row; a versioned asset name (e.g. `vertical-browser-0.1.1.apk`)
creates a second row. Do not delete old versioned assets until
installs from them are confirmed complete.

## Settings

The sidebar's settings button opens a dedicated settings screen
(`lib/widgets/settings_screen.dart`, model in `lib/settings.dart`).
It covers, all live-applied:

- Tab list: length presets short / standard / long (4 / 7 / 12 rows),
  row height in 1px steps (40-64px, presets 44 / 52 / 60).
- Font sizes in 1sp steps, with a live preview row: tab title
  (12-18sp), domain / state line (10-16sp), project bar (12-18sp).
- Widget area: show / hide, and height cap in 1% steps (20-40% of
  the screen height; default 30%).
- Left pill: reset the dragged position to the default (56% of the
  screen height). "Reset all" restores every setting to its default.

Settings live in SharedPreferences under plain `vb_` key names
(`vb_list_length`, `vb_row_height`, `vb_row_height_px`,
`vb_title_font_size`, `vb_meta_font_size`, `vb_project_font_size`,
`vb_widget_area_max`, `vb_widget_area_visible`, `vb_pill_top`).
Every change prints one line per changed key with `debugPrint`:

```
VB_SETTINGS vb_title_font_size=16.0
```

Verify a change later with adb, no screenshot needed:

```
adb logcat -s flutter | grep VB_SETTINGS
```

The settings screen also has a "現在の設定をログに出力" button that
prints the whole current configuration at once. The preference file
itself can be dumped on a debuggable build:

```
adb shell run-as dev.moriya.verticalbrowser cat \
  shared_prefs/dev.moriya.verticalbrowser.xml
```

## Agent search (ripgrep)

The agent's data policy is MD + JSONL, plain text, so the agent's
`searchMd` tool searches the whole workspace with one tool
(`lib/agent_tools.dart`, implementation in `lib/ripgrep.dart`).
ripgrep has no official Android release, so the binary is
cross-compiled from source in CI (step "Build ripgrep for Android" in
`build.yml` and `release.yml`): ripgrep `14.1.1` via `cargo-ndk`
(`-t arm64-v8a -t x86_64 build --release`, NDK `27.2.12479018`),
shipped in the APK under `android/app/src/main/assets/rg/<abi>/rg`
(`arm64-v8a` for moto g05, `x86_64` for the emulator). The built
binaries are gitignored; only `assets/rg/README.md` is tracked.

At startup the Kotlin side
(`android/app/src/main/kotlin/dev/moriya/verticalbrowser/RipgrepRunner.kt`)
copies the binary for the device ABI to the app's private directory
(`<filesDir>/rg/rg`), makes it executable, and calls it through
`ProcessBuilder` with an argument list — never through a shell.
External storage is mounted `noexec`, so the private directory is the
only place it can live. The Dart side validates the arguments and
parses the `--json` output; the Kotlin side is the trust boundary.

Agent constraints (enforced on both sides):

- Search root is confined to the workspace (`<filesDir>/workspace`);
  a root outside it is rejected.
- Only `*.md` and `*.jsonl` are searched (the unified data formats).
- `--no-ignore` is passed, so a `.gitignore` in the workspace can
  never hide the user's own notes from the agent.
- `rg --json`, `-j 2` threads, at most 200 matches, 10 s timeout
  (moto g05 is low-spec).

Verify later with adb, no screenshot needed:

```
adb logcat -s flutter | grep RG_SEARCH
  RG_SEARCH ready ripgrep 14.1.1
  RG_SEARCH query=vertical matches=3 truncated=false
adb shell run-as dev.moriya.verticalbrowser ls -l files/rg
adb shell run-as dev.moriya.verticalbrowser files/rg/rg --version
```
