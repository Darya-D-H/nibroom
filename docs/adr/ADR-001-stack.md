# ADR-001: Application stack

**Status:** Proposed. The CRDT library is decided in [ADR-004](ADR-004-crdt.md). Pen input still needs its spike.
**Date:** 2026-12-25

## Context
Nibroom needs one codebase for Windows, macOS, Linux, Android, and iOS/iPadOS, with good pen input and CRDT sync (spec Section 2.1). It will be open source under Apache-2.0 (Q9).

## Decision
Flutter, Stylet, Loro, SQLite, and `bonsoir`. Loro is used through our fork of `loro_crdt` ([ADR-004](ADR-004-crdt.md)).

## Consequences

**Positive**
- One UI codebase covers all five platforms.
- No dependency checked so far blocks an Apache-2.0 release.
- `cryptography` exposes X25519 with any 32-byte u-coordinate as the base point (`X25519().sharedSecretKey(keyPair:, remotePublicKey:)`). That makes CPace possible without a new dependency (ADR-002).

**Negative**
- We own the canvas rendering layer.
- Every new dependency needs a license check before it is added. An incompatible license reopens this ADR.
- Released apps must include the dependencies' license notices.
- **A build downloads a program file.** On Windows and Linux, `sqlite3` (used by `sqflite_common_ffi`) fetches a prebuilt SQLite from its GitHub releases. It checks the SHA-256 against a list inside the package, and `pubspec.lock` pins the package. That protects against a changed download, not against a malicious release of the package. Before the first release, decide whether to keep a copy ourselves or build SQLite from source.
- Commits, PRs, and code comments carry no agent attribution, and no agent-specific instruction or config file is committed. The `commit-msg` hook that checks commits is a local backstop only; it does not travel with the repo.

**Risks**
- Stylet and `loro_crdt` are young, single-maintainer packages (spec Section 2.6).

### Dependency licenses
Read from each project's LICENSE file or registry entry on 2026-12-25. Transitive dependencies are checked only where a row says so; the rest is due before Phase 1.

| Dependency | License | OK for Apache-2.0 |
|---|---|---|
| Flutter | BSD-3-Clause | Yes |
| Stylet | MIT | Yes |
| Loro, `loro_crdt` | MIT; contains MPL-2.0 libraries (`imbl`, `imbl-sized-chunks` in Loro 1.21.3) | Yes, with conditions; see `NOTICE` and ADR-004 |
| `bonsoir` | MIT | Yes |
| `sqflite` | BSD-2-Clause | Yes |
| `sqflite_common_ffi` 2.4.8 | BSD-2-Clause. Its 23 transitive packages, checked 2026-12-26, are BSD-2, BSD-3, or MIT. One of them, `sqlite3`, downloads a prebuilt SQLite (public domain) from GitHub during the build and checks its SHA-256 | Yes |
| `archive` 4.8.0 (`.nibroom` files, ADR-007) | MIT, with parts under BSD-3-Clause and MIT (`LICENSE-other.md`). Adds `posix` (MIT) | Yes; keep both license files when redistributing |
| `cryptography` | Apache-2.0 | Yes; keep its license text when redistributing |
| `web_socket_channel` | BSD-3-Clause | Yes |
| `test` (development only) | BSD-3-Clause | Yes; not shipped in the app |

### Setup
On Windows, install the Dart SDK with `winget install --id Google.DartSDK -e --source winget`. The ID `DartSDK.Dart` does not exist. winget covers Windows only; CI on Linux or macOS needs its own install step.

Loro also needs Rust: install [rustup](https://rustup.rs). The first build downloads the Rust version it needs.

## Alternatives considered
- **Tauri 2:** mature Yjs (JS), but web-canvas pen input is a bigger risk on tablets.
- **React Native:** weak on Linux and desktop.
- **.NET MAUI:** no Linux.
- **Rust + WebGPU:** covers all platforms, but the UI must be built from scratch.
