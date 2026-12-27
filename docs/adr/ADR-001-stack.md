# ADR-001: Application stack

**Status:** Accepted for Phase 0 (2026-12-26). Real pens must pass before Phase 2 ends, see [Pen input](#pen-input).
**Date:** 2026-12-25

## Context
Nibroom needs one codebase for Windows, macOS, Linux, Android, and iOS/iPadOS, with good pen input and CRDT sync (spec Section 2.1). It will be open source under Apache-2.0 (Q9).

## Decision
Flutter 3.50.4, Stylet, Loro, SQLite, and `bonsoir`. Loro is used through our fork of `loro_crdt` ([ADR-004](ADR-004-crdt.md)), and Stylet through [our fork](https://github.com/Darya-D-H/stylet), tag `v0.1.4+nibroom.1`.

### Pen input
Why the stack is accepted for Phase 0:

- **The fork:** Stylet 0.1.4 plus three fixes that upstream hasn't merged, and nothing else. Their authors stay credited. Without the Windows fix, no native pen data arrives there.
- **Our rules:** draw from Stylet's native stream, notice when it falls silent, and never save or send predicted points. They are in the `nibroom-pen` skill.
- **Latency:** the target is 3 frames + 5 ms, which is 26 ms at 144 Hz. Measured with a simulated pen at 144 Hz: 95% of stroke-starts within 15.1 ms in the clean baseline run, and 15.9 ms with 500 strokes on the board. The worst stroke in the spike's runs took 20.8 ms, and 34.8 ms in a later run beside a full-screen game.
- **Prediction:** Android and iPad through Stylet (read in the source, not run). None on Windows, macOS, or Linux.

**Phase 2 exit requires real-hardware pen verification on the platforms being released. Phase 0 gate accepts Windows simulated pen.** (Amended 2026-12-27; it first named all five platforms.)
- **v0.1:** Windows (Surface Pen if available, Wacom if available) and Android (S Pen).
- **Each later platform** tests its own pen before its release: Apple Pencil on iPad, Wacom on macOS and Linux.
- **If a platform's pen isn't available,** say so in the release notes. Available today: a Galaxy Tab S9 with S Pen. No pen for Windows is confirmed yet, so its test may be deferred.

The verification must cover pressure, 60 and 120 Hz screens, Bluetooth delay, and palm rejection. Nothing has run outside Windows, and we have never compiled the two iPad fixes.

Details: [Q2 and Q8 design](../design/Q2-Q8-pen.md).

### Platforms and distribution (2026-12-27)
- **v0.1 is released on Windows and Android.** The stack still covers all five platforms, and CI builds them all. Reasons: [Q6](../design/Q6-mvp-scope.md).
- **Through GitHub Releases,** with an MSI or EXE for Windows and an APK for Android. No store before v0.2. Details: [RELEASE.md](../../RELEASE.md).

## Consequences

**Positive**
- One UI codebase covers all five platforms.
- No dependency checked so far blocks an Apache-2.0 release.
- `cryptography` exposes X25519 with any 32-byte u-coordinate as the base point (`X25519().sharedSecretKey(keyPair:, remotePublicKey:)`). That makes CPace possible without a new dependency (ADR-002).

**Negative**
- We own the canvas rendering layer.
- Every new dependency needs a license check before it is added. An incompatible license reopens this ADR.
- Every Stylet update has to keep the three fixes, until upstream merges them.
- At 60 Hz, the pen will feel slow on Windows, which has no prediction. Known limitation of v0.1.
- Released apps must include the dependencies' license notices.
- **A build downloads a program file.** On Windows and Linux, `sqlite3` (used by `sqflite_common_ffi`) fetches a prebuilt SQLite from its GitHub releases. It checks the SHA-256 against a list inside the package, and `pubspec.lock` pins the package. That protects against a changed download, not against a malicious release of the package. Before the first release, decide whether to keep a copy ourselves or build SQLite from source.
- Commits, PRs, and code comments carry no agent attribution, and no agent-specific instruction or config file is committed. The `commit-msg` hook that checks commits is a local backstop only; it does not travel with the repo.

**Risks**
- Stylet and `loro_crdt` are young, single-maintainer packages (spec Section 2.6).

### Dependency licenses
Read from each project's LICENSE file or registry entry on 2026-12-25. Transitive dependencies were checked on 2026-12-27, see [below](#transitive-dependencies).

| Dependency | License | OK for Apache-2.0 |
|---|---|---|
| Flutter 3.50.4, with `flutter_test` | BSD-3-Clause | Yes |
| Stylet, our fork `v0.1.4+nibroom.1` | MIT, same as the original. The 24 hosted packages in the pen spike's lock file, checked 2026-12-26, are BSD-3 or Apache-2.0. On Android it adds `androidx.input:input-motionprediction` (Apache-2.0, and so are the 16 packages it brings along, read from their published descriptions on 2026-12-28) | Yes; keep the license text when redistributing |
| Loro, `loro_crdt` | MIT; contains MPL-2.0 libraries (`imbl`, `imbl-sized-chunks` in Loro 1.21.3) | Yes, with conditions; see `NOTICE` and ADR-004 |
| `bonsoir` 7.1.6 | MIT. On Linux it adds `dbus` 0.8.1 (**MPL-2.0**) | Yes, with conditions on Linux, see below |
| `sqflite` | BSD-2-Clause | Yes |
| `sqflite_common_ffi` 2.4.8 | BSD-2-Clause. Its 23 transitive packages, checked 2026-12-26, are BSD-2, BSD-3, or MIT. One of them, `sqlite3`, downloads a prebuilt SQLite (public domain) from GitHub during the build and checks its SHA-256 | Yes |
| `archive` 4.8.0 (`.nibroom` files, ADR-007) | MIT, with parts under BSD-3-Clause and MIT (`LICENSE-other.md`). Adds `posix` (MIT) | Yes; keep both license files when redistributing |
| `cryptography` | Apache-2.0 | Yes; keep its license text when redistributing |
| `web_socket_channel` | BSD-3-Clause | Yes |
| `test` (development only) | BSD-3-Clause | Yes; not shipped in the app |

### Transitive dependencies
Checked on 2026-12-27 for the packages above plus `material_ui`, resolved together for all platforms. **No license blocks us.** Every Dart package's license file was read by a script that recognizes the standard texts, and unusual results were read by hand. For Rust, the script used the license each library declares.

| Part | Result |
|---|---|
| Dart packages | MIT, BSD-2, BSD-3, or Apache-2.0. One exception: `dbus` |
| `dbus` 0.8.1 | **MPL-2.0.** Only `bonsoir` on Linux needs it, so v0.1 on Windows and Android shouldn't contain it. Same conditions as for Loro's MPL libraries: don't modify it, and list it in `NOTICE` with its license and source before the first Linux release |
| Rust libraries on Windows and Android (86 and 85, without build tools) | All are in the fork's `THIRD_PARTY_NOTICES.md`. Permissive, except the two known MPL-2.0 libraries |
| Flutter engine | Its license file names no GPL or LGPL component |
| `material_ui` 1.14.0 | BSD-3-Clause. Checked in advance; not a decision to use it |

**The app's license list is incomplete by default.** Flutter collects only each package's `LICENSE` file. In the built demo, the license texts of the Rust libraries are missing, including the MPL-2.0 text. `archive` has a second file, `LICENSE-other.md`, that would be missed the same way. The app must add both files itself (`LicenseRegistry`).

**Not checked:** libraries that a Linux system provides, and packages not chosen yet. A real Android build may pick newer versions of the AndroidX packages, so check the first APK again. Check again whenever a lock file changes.

### Setup
On Windows, install the Dart SDK with `winget install --id Google.DartSDK -e --source winget`. The ID `DartSDK.Dart` does not exist. winget covers Windows only; CI on Linux or macOS needs its own install step.

The app needs Flutter 3.50.4, which brings its own Dart. `flutter build windows` also needs, on Windows:
- Visual Studio 2022 with the "Desktop development with C++" workload, including "C++ CMake tools for Windows". The CMake component alone is not enough.
- Developer Mode, because Flutter links plugins with symlinks.

Loro also needs Rust: install [rustup](https://rustup.rs). The first build downloads the Rust version it needs.

## Alternatives considered
- **Tauri 2:** mature Yjs (JS), but web-canvas pen input is a bigger risk on tablets.
- **React Native:** weak on Linux and desktop.
- **.NET MAUI:** no Linux.
- **Rust + WebGPU:** covers all platforms, but the UI must be built from scratch.
