# ADR-004: CRDT library

**Status:** Accepted. The Q1 spike passed with Loro 1.21.3, through our fork of `loro_crdt`.
**Date:** 2026-12-25

## Context
Every member holds a full copy of the board and edits it offline. The copies must merge into the same board, each user must be able to undo only their own edits, and a damaged or hostile update must not break a board. A kicked member keeps the old board key (ADR-002), so any crash that a crafted update can reach is a blocker.

The original plan was `yjs_dart`, a pure-Dart port, behind an interface so it could be swapped for Rust `yrs`. The spike tested four libraries, and both pure-Dart ones failed. Loro and `yrs` store data in different formats, so an interface can't make them interchangeable.

The full results are in the [Q1 design](../design/Q1-crdt-spike.md). The code is in [`spike/q1`](../../spike/q1).

## Decision

**Loro 1.21.3, through our fork [Darya-D-H/loro_crdt](https://github.com/Darya-D-H/loro_crdt), tag `v0.1.2`.**

```yaml
loro_crdt:
  git:
    url: https://github.com/Darya-D-H/loro_crdt.git
    ref: v0.1.2
    path: packages/loro_crdt
```

**What we use**

| Need | Loro |
|---|---|
| Board document | `LoroDoc` |
| Sticky note text | `LoroText` |
| Undo of a user's own edits | `UndoManager` |
| Cursors, presence, and strokes in progress (ephemeral state) | `EphemeralStore`. We still encrypt and send the bytes ourselves |
| Leaving Loro | Export to neutral JSON |

**The fork**
- It is a GitHub fork of [dspiteself/loro-dart](https://github.com/dspiteself/loro-dart), so fixes can be offered upstream.
- It changes two Loro version numbers from 1.16.2 to 1.21.3, adds one character that the new version needs, and adds the A3 damaged-updates test. The package version, lock file, third-party notices, and README follow from that.
- `v0.1.2` (2026-12-25) also limits how deeply values can be nested when they are read, with a test. Without it, a crafted update crashed the app ([ADR-005](ADR-005-element-model.md)). This is our first fix to the binding's own code. Nothing else changes.
- **Versions:** the package continues upstream's numbering, so upstream 0.1.0 became 0.1.1, then 0.1.2. The README says which Loro version is inside. Depend on a tag, never a branch.
- The prebuilt web module still contains Loro 1.16.2. Nibroom doesn't use it. Rebuild it before any web client.
- Publishing on pub.dev is a v0.2 question.

**Upgrade policy**

| Change | What we do |
|---|---|
| Security fix | Upgrade at once, run the full Q1 suite, merge |
| Bug fix that affects Nibroom | Upgrade, run the full Q1 suite, merge |
| Other Loro release | Only with a reason, such as a needed feature. Run the full suite, not only the changed area |
| Fix in the upstream binding | Watch upstream, cherry-pick what is relevant, run the tests |
| No upstream activity by v0.2 | Choose between keeping the fork and writing our own binding (about 1 to 2 weeks, estimated) |

**Damaged and hostile updates**
- Catch any error from importing an update, close that connection, and keep the local board readable.
- Catching the error is not enough. In Loro 1.16.2, the open document stayed unusable afterwards. Reload the last good copy; in the spike this recovered all 60 of 60 broken documents.
- Never save, or pass on, an update that failed to import.

## Results

Measured on Windows with Dart 3.14.1. "Differ" means that members ended with different boards.

| Test | Loro 1.21.3 (chosen) | `yrs-dart` 0.1.0 | `dart_crdt` 0.4.0 | `yjs_dart` 1.1.15 |
|---|---|---|---|---|
| Crash A: unknown root | PASS | PASS | PASS | PASS |
| Crash B: nested text | PASS | PASS | PASS | PASS |
| Crash C: early updates | PASS | PASS | PASS | **FAIL**, throws |
| 2,000 damaged updates: boards left unusable | PASS, 0 | **FAIL**, 145 | PASS, 0 | **FAIL**, 1 |
| Convergence, 200 sessions | PASS, 0 differ | **FAIL**, 11 to 15 differ | PASS, 0 differ | **FAIL**, 200 fail |
| Convergence with undo, 200 sessions | PASS, 0 differ | **FAIL**, 48 to 50 differ | **FAIL**, 10 differ | **FAIL**, 200 fail |
| Undo across sessions | PASS | PASS | Not run | Not run |
| Repeated ordinary undo | PASS, 1 run | **FAIL**, process crashed in 7 of 11 runs | Not run | Not run |
| Presence | PASS. Not saved in the board, works after a reconnect | None in the binding: 150 to 250 lines, 2 to 3 days (estimated) | PASS | PASS |
| JSON export, rebuilt in another library | PASS | PASS | Not run | Not run |
| New member loads 10,000 elements (target 1 s) | 0.19 s | 0.10 s | **9.2 s** | 0.33 s |
| Updates per second (target 100) | 10,417 | 746 | **82** | 1,208 |
| Yjs compatibility | FAIL, warning only | PASS | FAIL | Single values only |

- The published `loro_crdt` 0.1.0, with Loro 1.16.2, fails the damaged-updates test: 7 of 2,000. It loaded the 10,000 elements in 0.23 s and handled 7,194 updates per second.
- The `yrs-dart` convergence failures happen only when updates arrive out of order.
- The damaged updates carry valid checksums, as an attacker's would.

## Consequences

**Positive**
- Per-user undo and ephemeral presence are included. We write neither.
- Every blocker test passes, with speed well above the targets.
- ADR-002 and ADR-003 are unaffected. Neither depends on the CRDT library.

**Negative**
- Contributors need Rust (rustup), because there are no prebuilt native binaries. Clone to first passing test took about 5 minutes with Rust already installed.
- We maintain a fork, and our CI must build it for five platforms.
- Boards are saved in Loro's own format.
- The rule to keep all CRDT calls behind one interface is dropped.

**Risks**
- **One-person binding:** the upstream author hasn't answered pull requests since November 2026. The fork and the upgrade policy reduce this; the maintenance work is ours.
- **Platforms:** we have tested only on Windows. Upstream's CI passed on all five platforms, but with Loro 1.16.2. Our fork has not run on macOS, Linux, Android, iOS, or any phone. **Cross-platform CI for the fork is a Phase 1 deliverable;** the upstream workflow comes with it, but is not switched on.
- **Hostile updates:** random damage with valid checksums, an unknown root, the wrong content in our roots, and a foreign sub-document are tested. Updates built by someone who knows Loro's format in detail are not. Add that test in v0.2.
- **MPL-2.0 dependencies:** see below.
- **Memory use** was untested here. ADR-005 has the numbers.
- **Same-millisecond writes:** `EphemeralStore` can ignore a second write to the same key within one millisecond.
- **Format lock-in:** Loro can't read Yjs data. The way out is the JSON export, which is tested. It loses edit and undo history, and an imported board gets a new `boardId`. No boards exist yet, so switching today would cost nothing in converted files.

**MPL-2.0**

Loro 1.21.3 contains two libraries under MPL-2.0 or later, `imbl` and `imbl-sized-chunks`. Loro 1.16.2 contained three. They can't be removed.
- Nibroom stays under Apache-2.0. MPL-2.0 covers only its own files.
- Never modify those libraries' source files. The fork's edits don't touch them. A change that does alters our obligations: stop and raise it.
- [`NOTICE`](../../NOTICE) lists them with links to their source. Released apps must also include the fork's `THIRD_PARTY_NOTICES.md`, which has the license texts.
- This is our reading, not legal advice.

**Skills updated:** `nibroom-crdt`, `nibroom-architecture`, `nibroom-testing`, `nibroom-networking`, `nibroom-security`, `verify`.

## Alternatives considered
- **`yjs_dart`:** no commits since February 22, 2026, and one author. It throws when updates arrive early. It also corrupts text received from someone else: adding "!" after "hello" in "hello world" gives "hello world! world". Fixing it means rewriting its text layer.
- **`dart_crdt`:** undo left members with different boards in 10 of 200 sessions, and didn't restore moved or deleted elements. A new member waited 9.2 seconds for 10,000 elements. Correct undo is hard to add to a CRDT from outside.
- **`yrs-dart`:** damaged updates break boards, deletions come back when updates arrive out of order, and undo can crash the app. Presence would have to be built. The newest `yrs` fixes the lost deletions, but the binding doesn't compile with it.
- **Fix `yjs_dart` ourselves:** at least two bugs in its core, probably more. We would own a CRDT.
- **Wait for the Phase 0 gate, or write our own CRDT:** nothing in the results supports it, and a hand-written CRDT would be the riskiest code in the app.
