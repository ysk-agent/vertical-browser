# Bundled ripgrep binaries (agent "search MD" tool)

One `rg` binary per Android ABI, built by CI — never committed:

```
android/app/src/main/jniLibs/
  arm64-v8a/librg.so  # moto g05 (and most Android phones)
  x86_64/librg.so     # emulator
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

The binary must ship as a native library (`librg.so` in
`jniLibs/<abi>/`), not as an asset copied to the app's private
directory. SELinux denies `execute_no_trans` on `app_data_file`,
so a binary in `<filesDir>/rg/rg` can never run even with the
executable bit set (verified on the emulator: mode was 0711, the
mount was not `noexec`, and the denial was
`avc: denied { execute_no_trans }` for `app_data_file`).
The APK installer extracts `jniLibs/<abi>/librg.so` to the native
library dir with exec permission, which is the executable location:
its files come from the signed APK, so the app may execute them.
This needs `packagingOptions.jniLibs.useLegacyPackaging = true` in
`android/app/build.gradle.kts` (the Flutter default loads the .so
files straight from the APK and leaves the native library dir
empty, so there would be no `librg.so` to execute; setting
`extractNativeLibs` in the manifest is rejected by AGP).

At startup the Kotlin side (`RipgrepRunner.kt`) just verifies the
binary is present and executable in the native library dir and
calls it through `ProcessBuilder` with an argument list — never
through a shell. External storage is mounted `noexec`, so it can
never be used here. The built binaries are gitignored; only this
README is tracked.
