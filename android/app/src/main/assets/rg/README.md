# Bundled ripgrep binaries (agent "search MD" tool)

One `rg` binary per Android ABI, built by CI — never committed:

```
android/app/src/main/assets/rg/
  arm64-v8a/rg    # moto g05 (and most Android phones)
  x86_64/rg       # emulator
```

## Provenance

ripgrep has no official Android release, so the binaries are
cross-compiled from source in CI (`.github/workflows/build.yml` and
`release.yml`, step "Build ripgrep for Android"):

- ripgrep source, pinned tag `14.1.1`
  (`https://github.com/BurntSushi/ripgrep.git`)
- `cargo-ndk` (`-t arm64-v8a -t x86_64 build --release`),
  NDK `27.2.12479018`, Rust stable
- the binaries are stripped with the NDK `llvm-strip` afterwards:
  ripgrep's release profile keeps debug info (~32 MB per binary),
  stripped it is ~6 MB, which matters for the APK size on a
  low-spec phone

Neither binary can execute on the Linux CI runner (both link
against Android's bionic libc), so CI verifies them with `file`
output and size; execution is verified on-device or on the emulator
after install (`rg --version`).

## Runtime

At startup the Kotlin side (`RipgrepRunner.kt`) copies the binary for
the device ABI from these assets to the app's private directory
(`<filesDir>/rg/rg`), makes it executable, and calls it through
`ProcessBuilder` with an argument list — never through a shell.
External storage is mounted `noexec`, so the private directory is the
only place it can live. The built binaries are gitignored; only this
README is tracked.
