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
- Flutter + Stylet + SQLite + `bonsoir`, one codebase for Windows, macOS, Linux, Android, and iOS/iPadOS.
- CRDT: undecided, between Loro and `yrs-dart` (Q1). `yjs_dart` failed crash test C and duplicates text; `dart_crdt` failed undo and took 9.2 seconds to load a 10,000-element board for a new member. Don't use either.
- SQLite: `sqflite` on Android/iOS/macOS, `sqflite_common_ffi` on Windows/Linux.
- No UDP broadcast on iOS; use Bonjour there.
- Don't use Flutter 3.50.0–3.50.2 (Linux/Wayland stylus latency).
- No outbound internet calls in the core product.
- Every new dependency needs an ADR and a verified license compatible with Apache-2.0.

**Working in this repo**
- No agent attribution in commit messages, PR titles or bodies, or code comments: no agent co-author trailers, no "Generated with" lines.
- Every commit is authored by the maintainer's configured git identity.
- Never commit an agent-specific instruction or config file. Skills in `.agents/skills/` are the exception.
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
- `multicast_dns` for hosting: it can browse but not advertise.

## Decisions that affect this
- ADR-001 — Application stack — Flutter, Stylet, SQLite, `bonsoir`; CRDT library pending. Proposed.
- ADR-002 — Board identity and keys — CPace on the `cryptography` package, shared board key, any member can host. Accepted.
- ADR-003 — Host migration — tap to host, no automatic election, a settled host is never forced off. Accepted.

## Open questions
- Loro or `yrs-dart` (Q1, ADR-004 planned)
- Native pen fallback per platform (Q8)
- Licenses of transitive dependencies (due before Phase 1)
