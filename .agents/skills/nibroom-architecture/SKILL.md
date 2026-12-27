---
name: nibroom-architecture
description: Stack constraints, dependency rules, and repo working rules for Nibroom. Apply when choosing or adding a dependency, changing the stack, or committing, pushing, or opening a PR.
---

# nibroom-architecture

## When to use
- Adding, replacing, or upgrading a dependency
- Proposing a change to the stack or supported platforms
- Committing, pushing, opening a PR, or using the GitHub API

## Rules

**Stack**
- Flutter 3.50.4 + Stylet + Loro + SQLite + `bonsoir`, one codebase for Windows, macOS, Linux, Android, and iOS/iPadOS.
- **v0.1 is released on Windows and Android only,** through GitHub Releases (`RELEASE.md`). Keep all five platforms building in CI, and don't add code that rules one out.
- Build only what spec 3.1 lists for v0.1. What is deferred is under v0.2 in spec 3.4.
- Pen input: Stylet through our fork, tag `v0.1.4+nibroom.1`. Rules are in `nibroom-pen`.
- CRDT: Loro 1.21.3 through our fork of `loro_crdt`. Rules are in `nibroom-crdt`.
- Contributors need Rust (rustup). The Loro library is compiled from source on each developer's machine.
- SQLite: `sqflite` on Android/iOS/macOS, `sqflite_common_ffi` on Windows/Linux.
- No UDP broadcast on iOS; use Bonjour there.
- Don't use Flutter 3.50.0–3.50.2 (Linux/Wayland stylus latency).
- No outbound internet calls in the core product.
- Every new dependency needs an ADR and a verified license compatible with Apache-2.0. Check what it brings along too, whenever a lock file changes (ADR-001).
- The app must add the fork's `THIRD_PARTY_NOTICES.md` and `archive`'s `LICENSE-other.md` to its license page. Flutter doesn't collect them.
- Before a Linux release, add `dbus` (MPL-2.0, through `bonsoir`) to `NOTICE`. Never modify it.

**Working in this repo**
- No agent attribution in commit messages, PR titles or bodies, or code comments: no agent co-author trailers, no "Generated with" lines.
- Every commit is authored by the maintainer's configured git identity.
- Never commit an agent-specific instruction or config file. Skills in `.agents/skills/` are the exception.
- `main` is protected. Work on a branch and open a PR; the maintainer merges.
- Allowed without asking: `git add`, `commit`, `push`; `gh repo create`; `gh pr create`; `gh api`.
- Ask first: force-push, history rewrite, deletion, anything touching other repos, anything else destructive or irreversible.
- A local `commit-msg` hook rejects agent attribution. Hooks are not pushed, so a fresh clone doesn't have it. Follow the rule either way, and never skip the hook with `--no-verify`.

## Patterns
### Adding a dependency
Check that it supports all five platforms, read its LICENSE file, record both in an ADR, then add it.

## Anti-patterns
- Tauri 2: web-canvas pen input is a bigger risk on tablets. The original plan used it; the project moved to Flutter for pen input on five platforms and gave up the mature Yjs (JS) library.
- React Native: weak on Linux and desktop.
- .NET MAUI: no Linux.
- `yjs_dart`: throws when updates arrive early, and corrupts received text.
- `dart_crdt`: undo leaves members with different boards, and joining a 10,000-element board takes 9.2 seconds.
- `yrs-dart`: loses deletions when updates arrive out of order, and undo can crash the app.
- `multicast_dns` for hosting: it can browse but not advertise.

## Decisions that affect this
- ADR-001 — Application stack — Flutter, Stylet through our fork, SQLite, `bonsoir`. Accepted for Phase 0; real pens must pass before Phase 2 ends.
- ADR-002 — Board identity and keys — CPace on the `cryptography` package, shared board key, any member can host. Accepted.
- ADR-003 — Host migration — tap to host, no automatic election, a settled host is never forced off. Accepted.
- ADR-004 — CRDT library — Loro 1.21.3 through our fork of `loro_crdt`. Accepted.
- ADR-005 — Canvas element model — element map plus a z-order list of ids; deleting hides, never removes. Accepted.
- ADR-006 — Transport and discovery — one encrypted WebSocket per member, 64 KB frames, slow reading instead of disconnecting, QR code and address when discovery fails. Accepted.
- ADR-007 — Persistence — SQLite, numbered updates, two verified snapshots, size limits. Accepted.

## Open questions
- `material_ui`: Flutter 3.50 deprecates its built-in Material library in favor of this package. The demo still uses the built-in one. Decide in Phase 1, with an ADR
- Packages to choose for v0.1, each with a license check: showing and scanning QR codes, picking files, and building the Windows installer
