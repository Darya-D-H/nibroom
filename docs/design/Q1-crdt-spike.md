# Q1: CRDT spike

**Status:** Draft. The spike has not been run.
**Decides:** which CRDT library Nibroom uses. The result becomes ADR-004.
**Limit:** one day.

Facts below come from pub.dev, GitHub, crates.io, and the packages' source, read on 2026-12-25. Nothing has been executed yet. Anything not checked says so.

## Maintenance check

| Package | Latest | Activity | Notes |
|---|---|---|---|
| [`yjs_dart`](https://pub.dev/packages/yjs_dart) | 1.1.15, 2026-02-22 | 71 commits, one author, none since the release | 12 versions in 4 days. 2 open issues. Port of Yjs 14.0.0-22, a prerelease. BSD-3-Clause |
| [`dart_crdt`](https://pub.dev/packages/dart_crdt) | 0.4.0, 2026-07-16 | 8 commits, one author | **New to this project.** Pure Dart. About 500 tests, including random convergence and out-of-order updates. API may change before 1.0. Apache-2.0 |
| [`yrs-dart`](https://github.com/terra-firma-labs/yrs-dart) | 0.1.0, 2026-07-26 | 1 public commit, one author | On GitHub only, not on pub.dev. Its README says "not recommended for production". No Awareness. Uses `yrs` 0.26; the current version is 0.28.2. MIT |
| [`loro_crdt`](https://pub.dev/packages/loro_crdt) | 0.1.0, 2026-10-15 | 5 commits, one author | Bindings to the Rust library Loro. Has undo and presence. Its README reports CI on all five platforms. MIT |
| [`y_crdt`](https://pub.dev/packages/y_crdt) | 0.2.0, 2026-07-25 | Active parent project | Runs `yrs` as WebAssembly. Its runtime has an [open bug on Dart 3.14](https://github.com/juancastillo0/wasm_run/issues/81), the version used here. Ruled out |
| [`ydart`](https://pub.dev/packages/ydart) | 0.0.1, 2023-12-11 | Repository no longer exists | Ruled out |

Every usable option has a single maintainer. The interface around the CRDT is needed whichever one wins.

**What this changes:** the fallback is no longer only 1 to 2 weeks of FFI work. `dart_crdt` is a second pure-Dart port that could run the same tests on the same day, and `yrs-dart` is a starting point for a binding.

## The reported crash is two separate questions

[yjs-dart#2](https://github.com/jagtesh/yjs-dart/issues/2) is not about pending updates.

**A. Unknown root type (the reported crash).** When an update names a root object the app hasn't registered, `yjs_dart` registers it as a `YMap`. A later `getText` casts that `YMap` to `YText` and throws. The code is still like this in 1.1.15 and on `main`, and the issue has no replies, so **expect this test to reproduce the crash**.

Only root objects are affected. A nested object carries its type in the update. Nibroom needs two roots, `elements` and `order`, and sticky-note text is nested inside an element. Registering both roots before applying any update should avoid the crash.

**B. Missing earlier update.** An update that depends on one not yet received must wait, not crash or be lost. `yjs_dart` has code for this. One thing looks suspicious: its changelog says 1.1.8 moved the retry outside the transaction, to stop endless recursion, but in 1.1.15 the retry is inside it again. This test needs a time limit, because the failure may be a hang.

## Board used in the tests

```
elements: Y.Map (root)     id -> Y.Map
  stroke   { type, color, points }     points is a plain list, written once
  sticky   { type, x, y, text }        text is a nested Y.Text
  image    { type, x, y, assetHash }
order: Y.Array (root)      element ids, back to front
```

10 strokes, 3 sticky notes, 1 image. This is only a test shape; Q5 decides the real one.

`points` is a plain list because strokes are committed whole on pointer-up. It is also measured once as a nested `Y.Array`, to give Q5 a size comparison.

## Tests

Tests 1 to 6 are blockers and run first. Each has a 10-second limit, so a hang counts as a failure.

| # | Test | Passes when |
|---|---|---|
| 1 | **Basic operations.** Map, array, and text edits; full and incremental updates; state vectors | A second document built from the updates is equal |
| 2 | **Convergence.** Three documents make random edits and receive the updates in different orders, some twice. 200 fixed seeds | All three are equal, for every seed |
| 3a | **Unknown root type.** Apply an update, then ask for its root text | No exception |
| 3b | **Same, with both roots registered first** | No exception, content correct |
| 4 | **Missing earlier update.** Apply 2, 3, then 1. Include an edit to a nested `Y.Text` that hasn't arrived yet, and a delete that arrives before its insert | Nothing throws or hangs; the content is correct once 1 arrives |
| 5 | **Whiteboard.** Two peers start from the board above. Both add strokes and type into the same sticky note, at the same position, with an emoji. Sync both ways | Both are equal, and no typed character is lost or doubled |
| 6 | **Undo.** A and B edit the same sticky note and add strokes. A undoes, then redoes | Only A's edits change, on both peers. Remote edits never enter A's undo history |
| 7 | **Awareness.** Cursor, name, and a stroke in progress; one peer leaves | State arrives and is removed; the board document doesn't change |
| 8 | **Yjs in JavaScript.** Exchange updates both ways with `yjs` 13.6.33, the current stable release | Both sides are equal |

Test 8 is an addition. It shows whether a failure is a bug in the port or normal Yjs behavior. It also shows whether boards could move to `yrs` later without converting data, which the "swap behind an interface" plan assumes. `yjs` (MIT) would be used only in the spike.

As in Q3, check that the tests can fail: remove one update in test 2 and track every origin in test 6. Both must then fail.

### Performance

Soft targets, measured on this computer with a compiled program, not `dart test`. Report the median and the slowest of 5 runs. A phone will be slower and isn't measured.

| Measure | Target |
|---|---|
| 1,000 elements: update size, time to encode, time to apply | None; record it |
| 10,000 elements: sync a new peer, and a peer missing 100 elements | Under 1 second each |
| 100 updates per second for 10 seconds, on the 10,000-element board | No backlog; record the slowest update |

Each stroke has 100 points.

## Pass or fail

| Result | Effect |
|---|---|
| Test 1, 2, 3b, 4, 5, or 6 fails | **Blocker.** Stop testing this library and go to the fallbacks |
| Test 3a fails, 3b passes | **Needs your decision** (below) |
| Test 7 fails | Warning. Send presence as our own encrypted message; it doesn't need a CRDT |
| Test 8 fails | Warning. Moving to `yrs` later would need a data conversion |
| Performance misses a target, or a small API gap | Warning. Goes in ADR-004 Risks |

## If `yjs_dart` fails

All results are reported before anything is chosen.

| Option | Cost | Main risk |
|---|---|---|
| **1. `dart_crdt`** | Same tests, new adapter. Fits in the same day if `yjs_dart` fails early | One maintainer, young. Its docs don't name Yjs, so test 8 matters more. Text positions count whole characters, while Flutter counts UTF-16 units, so emoji need converting |
| **2. Rust `yrs`**, starting from `yrs-dart` | Less than writing it all. The earlier 1 to 2 weeks is an estimate for a full binding, and the remaining part hasn't been estimated | We would maintain a fork and native builds for five platforms |
| **3. Loro**, through `loro_crdt` | New adapter. The data format changes, but no boards exist yet, so there is nothing to convert today | Leaves the Yjs family. Bindings are two months old |
| **4. Keep `yjs_dart` with workarounds** | Depends on what failed | Safe only for 3a. Not acceptable if boards diverge or lose edits |
| **5. Decide at the Phase 0 gate, or write our own** | Unknown, likely the highest | A hand-written CRDT is the riskiest code in the app. Not recommended |

**Recommended order:** 1, 2, 3.

## Plan for the day

1. A small adapter for `yjs_dart`, with only the calls the tests need. This is a draft of the interface the spec requires.
2. Tests 1 to 6. Stop at the first blocker.
3. If a blocker fails, write the `dart_crdt` adapter and run tests 1 to 6 on it.
4. Tests 7 and 8 and the performance run, on whichever library is still standing.
5. Report. Every number is labeled measured or calculated.

If the day ends first, report what is done and what isn't. Don't extend it.

**Not covered:** the canvas, pen input, networking, storage, phones, and concurrent reordering in `order` (Q5).

## Decisions needed before the spike

1. **Does 3a alone rule out `yjs_dart`?** The original rule says a reproduced crash is a blocker. Recommended: count it as a warning if 3b passes, because Nibroom's roots are fixed. Under the strict rule, `yjs_dart` almost certainly fails, and the day should start with `dart_crdt`.
2. **May the spike include `dart_crdt` as the first fallback?** Recommended: yes.
