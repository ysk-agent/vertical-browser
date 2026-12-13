# Agent — vertical-browser

This file is the agent's instruction for the vertical browser's in-app
agent. It is written in English, per the long-term documents rule.
The agent is an executor, not an information unit. It never navigates
on its own; it acts through tools, and its background work is shown
in the UI only as a display-only widget row.

## Harness

A minimal harness in the style of pi: browser + Markdown specialised,
4–5 tools only. Future backends (Claude Code, Codex) are delegated
to via a meta-harness pattern, not built first.

Tools:

- `read page` — read the active page (title, URL, text).
- `save to MD` — save a page or a summary as Markdown under the
  workspace.
- `search tabs` — search open tabs and their subpages.
- `summarise` — summarise a page or a set of pages.
- `search MD` — search the workspace Markdown and JSONL with ripgrep
  (see below).

Approval-type actions, if any, belong in the thumb-reach lower area.
The agent widget is display-only; it never navigates anywhere.

## Data: Markdown and JSONL only

Unify everything into Markdown and JSONL. This is what makes the
agent overwhelmingly efficient.

- Markdown is for human-readable content: pages, summaries,
  references, goals. A Project holds references and goals as
  Markdown.
- JSONL is for append-only records: history, tab history, agent
  operation logs. One JSON object per line, appended, never rewritten
  in place.

Both are plain text. The agent reads them directly, without parsing
a binary format or querying a database. Ripgrep searches them as
they are.

## History is per Project

Tabs live directly under a Project, not inside a Task. History is
kept per Project: tab, subtabs, tabs history; task, subtasks, task
history; goal, subgoals, goal history. The bottom switcher is a
fixed 3-slot switch — main / child / history — with the position
fixed and only the noun changing.

A tab is always in history. Deleting a tab moves it to history, so
it can be restored from history. No undo snackbar is needed.

The Workspace is a directory structure (a physical storage place,
referable from multiple Projects). It is hidden from the frontend;
only a path appears in the Project detail sheet, under "behind"
(裏側).

## Search: ripgrep, not grep

The agent searches the workspace with ripgrep (`rg`), bundled in
the app. There is no official Android release of ripgrep, so the
binary is cross-compiled with cargo-ndk for `aarch64-linux-android`
(and `x86_64` for the emulator), built in CI, and put in `assets`.

At runtime the binary is copied from `assets` to the app's private
`filesDir`, made executable, and invoked directly with an argument
list via `ProcessBuilder` (Kotlin) or `Process.run` (Dart). Never
invoke it through a shell. External storage is `noexec`, so the
binary must live in a private directory. For reliability it may
alternatively be placed in `jniLibs` as `librg.so` and called via
`nativeLibraryDir`.

Agent constraints for every search:

- Search root is limited to the workspace. Never search outside it.
- Use `--json` and parse the structured output.
- Apply a result-count limit and a timeout on every call.
- Limit threads with `-j` for the low-spec target device (moto g05).
- Decide `--no-ignore` explicitly: ripgrep respects `.gitignore`
  by default. If workspace Markdown must be picked up without
  exception, use `--no-ignore` and record that decision.

### grep vs rg: command differences the agent must know

An LLM remembers `grep` better, because grep is older and more
common in training data. Most common flags are the same in both:
`-i`, `-v`, `-n`, `-w`, `-F`, `-e`, `-o`, `-c`, `-l`, `-A`, `-B`,
`-C`, `-q`.

The differences that matter:

- Recursion: `grep` needs `-r` and a file or directory argument.
  `rg` is recursive by default; `rg <pattern>` alone searches the
  current directory.
- Ignored files: `grep` does not read `.gitignore`. `rg` respects
  `.gitignore` and skips hidden files and binary files by default.
  Use `--hidden` to include hidden files, `--no-ignore` to ignore
  `.gitignore`.
- Line numbers: `grep` needs `-n`. `rg` shows line numbers by
  default.
- File-type filtering: `grep` uses `--include='*.md'`. `rg` uses
  `-g '*.md'`, `-tmd`, or `--type md`.
- Smart case: `rg -S` (a lowercase-only pattern is case-insensitive,
  a pattern with an uppercase letter is case-sensitive). `grep` has
  no equivalent.
- Structured output: `rg --json`. `grep` has no JSON output.
- Multiline: `rg -U`. `grep` needs `-Pzo`.
- PCRE2: `rg -P`. `grep -P` is similar, but `rg` defaults to the
  Rust regex engine.
- Replace: `rg --replace`. `grep` has no replace (use `sed`).

For agent use, prefer `rg` with `--json`. When in doubt, write the
`grep` form first, then translate it: drop `-r`, drop the directory
argument if it is the current directory, and add `--json` when
structured output is needed.

## Target device and performance

The target device is the moto g05: 6.67-inch, 720×1604, about
264 ppi, Android 15, 4 GB RAM. The Flutter emulator is aligned to
the moto g05 profile. Perceived performance on this low-spec device
is the point, not raw specs.

Apple's essence, as stated by Yosuke, is a UX group whose work is
making low-spec devices feel comfortable — not a tech company.
Apply that here: animation easing, sheet presentation, and tab
rendering are judged by how they feel on the moto g05, not by
benchmark numbers. The search sheet, for example, slides in from
the left with an Apple-style ease-out (fast start, smooth
deceleration), and the keyboard appears immediately on open.

Keep exactly one live WebView (the active tab's URL, loaded into the
single natively-hosted WebView MainActivity owns), avoid whole-screen
rebuilds on page load, and keep the sidebar list cheap: a tab row is
favicon + title + domain + state, 52 px by default, with its size
adjustable in Settings.
