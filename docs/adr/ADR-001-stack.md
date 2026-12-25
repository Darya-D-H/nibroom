# ADR-001: Application stack

**Status:** Proposed. The CRDT library is still open: Loro or `yrs-dart` (Q1).
**Date:** 2026-12-25

## Context
Nibroom needs one codebase for Windows, macOS, Linux, Android, and iOS/iPadOS, with good pen input and CRDT sync (spec Section 2.1). It will be open source under Apache-2.0 (Q9).

## Decision
Flutter, Stylet, SQLite, and `bonsoir`. The CRDT library is decided by the [Q1 spike](../design/Q1-crdt-spike.md) and will be recorded in ADR-004. `yjs_dart` failed crash test C and has a bug that duplicates text. `dart_crdt` failed undo, including across peers, and took 9.2 seconds to load a 10,000-element board for a new member. The choice is now Loro or `yrs-dart`.

## Consequences

**Positive**
- One UI codebase covers all five platforms.
- No dependency checked so far blocks an Apache-2.0 release.
- `cryptography` exposes X25519 with any 32-byte u-coordinate as the base point (`X25519().sharedSecretKey(keyPair:, remotePublicKey:)`). That makes CPace possible without a new dependency (ADR-002).

**Negative**
- We own the canvas rendering layer.
- Every new dependency needs a license check before it is added. An incompatible license reopens this ADR.
- Released apps must include the dependencies' license notices.
- Commits, PRs, and code comments carry no agent attribution, and no agent-specific instruction or config file is committed. The `commit-msg` hook that checks commits is a local backstop only; it does not travel with the repo.

**Risks**
- Stylet and both remaining CRDT bindings are young, single-maintainer packages (spec Section 2.6).

### Dependency licenses
Read from each project's LICENSE file or registry entry on 2026-12-25. Transitive dependencies are not checked yet; that is due before Phase 1.

| Dependency | License | OK for Apache-2.0 |
|---|---|---|
| Flutter | BSD-3-Clause | Yes |
| Stylet | MIT | Yes |
| `yrs`, `yrs-dart` | MIT | Yes |
| Loro, `loro_crdt` | MIT; contains MPL-2.0 libraries (`imbl`, `imbl-sized-chunks` in Loro 1.21.3) | Yes; include the MPL text, link their source, and don't modify them |
| `bonsoir` | MIT | Yes |
| `sqflite`, `sqflite_common_ffi` | BSD-2-Clause | Yes |
| `cryptography` | Apache-2.0 | Yes; keep its license text when redistributing |
| `web_socket_channel` | BSD-3-Clause | Yes |
| `test` (development only) | BSD-3-Clause | Yes; not shipped in the app |

### Setup
On Windows, install the Dart SDK with `winget install --id Google.DartSDK -e --source winget`. The ID `DartSDK.Dart` does not exist. winget covers Windows only; CI on Linux or macOS needs its own install step.

## Alternatives considered
- **Tauri 2:** mature Yjs (JS), but web-canvas pen input is a bigger risk on tablets.
- **React Native:** weak on Linux and desktop.
- **.NET MAUI:** no Linux.
- **Rust + WebGPU:** covers all platforms, but the UI must be built from scratch.
