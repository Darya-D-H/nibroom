# Q1: CRDT spike

**Status:** Draft. All four libraries are tested. **Recommended: Loro, on version 1.21.3 or later** ([round 2](#round-2-loro-and-yrs-dart)). Not decided yet; the decision becomes ADR-004.
**Decides:** which CRDT library Nibroom uses. The result becomes ADR-004.
**Limit:** one day.

## Round 2: Loro and yrs-dart

Run on 2026-12-25, on Windows with Dart 3.14.1 and Rust 1.90.0 (Loro) or 1.100.1 (yrs). Results are measured unless marked *calculated* or *read*.

**Result**
- **`yrs-dart` fails.** It loses deletions when updates arrive out of order, and it can crash the whole app during ordinary undo.
- **Loro passes with Loro 1.21.3, but not as published.** `loro_crdt` 0.1.0 contains Loro 1.16.2, where a forged update can make an open board unusable until it is reloaded. Moving the binding to 1.21.3 took two version numbers and one added character, and every blocker test then passed.

### Loro, through `loro_crdt` 0.1.0

| Test | As published (Loro 1.16.2) | Updated to Loro 1.21.3 |
|---|---|---|
| 3a. Unknown root text, then asked for | PASS | PASS |
| A1. Crafted update with an unknown root | PASS | PASS |
| A2. Crafted update with the wrong content in our roots | PASS | PASS |
| **A3. 2,000 damaged updates** | **FAIL:** 7 left the open board unusable | PASS: 0 |
| A3, larger: 20,000 sent straight to the Rust library | **FAIL:** 60. All 60 worked again after reloading the last good copy | PASS: 0 |
| A4. Crafted sub-document | PASS (rejected, not Loro data) | PASS |
| B. Nested text, element unknown to the receiver | PASS | PASS |
| C1. Updates arrive before the one they need | PASS | PASS |
| C2. Receiver hasn't created the roots yet | PASS | PASS |
| 1. Basic operations | PASS | PASS |
| 2. Convergence, 200 seeds | PASS, 0 differ | PASS, 0 differ |
| 2. Convergence with undo and redo, 200 seeds | PASS, 0 differ | PASS, 0 differ |
| 5. Whiteboard, two peers at once | PASS | PASS |
| 6. Undo: own edits only, each kind of edit, deleted note, element deleted by someone else | PASS | PASS |
| Undo across sessions (addition A) | PASS | PASS |
| 7. Presence (`EphemeralStore`) | PASS. NOTE: a second write to the same key within one millisecond can be ignored | PASS |
| Presence is not stored in the board, and returns after a reconnect (addition B) | PASS | PASS |
| Export to plain JSON, rebuilt in the other library (addition F) | PASS | PASS |
| 8. Official Yjs | FAIL, as expected: a different format. Warning only | Same |
| 10,000 elements: new peer applies | 0.23 s (target 1 s) | Not measured |
| 10,000 elements: peer missing 100 | 2.8 ms, slowest 109 ms | Not measured |
| 10,000 elements: encode, size | 92 ms, 18.1 MB | Not measured |
| Updates per second, 10,000 elements | 7,194 (target 100) | Not measured |

### `yrs-dart` 0.1.0

| Test | As published (yrs 0.26) | yrs 0.28.2 without the binding |
|---|---|---|
| 3a. Unknown root text, then asked for | PASS | |
| A1. Crafted update with an unknown root | PASS | |
| A2. Crafted update with the wrong content in our roots | PASS | |
| **A3. 2,000 damaged updates** | **FAIL:** 145 left the board unusable, mostly by storing invalid text | |
| A3, larger: 20,000 sent straight to the Rust library | **FAIL:** 130 unusable, 1,727 return invalid text | **FAIL:** 7 unusable |
| A4. Crafted sub-document | PASS | |
| B. Nested text, element unknown to the receiver | PASS | |
| C1. Updates arrive before the one they need | PASS | |
| C2. Receiver hasn't created the roots yet | PASS | |
| 1. Basic operations | PASS | |
| **2. Convergence, 200 seeds** | **FAIL:** 11 to 15 differ when updates arrive shuffled. A deleted element comes back until everything is sent again. In order: 0 differ | PASS, 0 differ on the same updates |
| **2. Convergence with undo and redo, 200 seeds** | **FAIL:** 48 to 50 differ when shuffled. In order: 0 differ | Not run. [Open bug](https://github.com/y-crdt/y-crdt/issues/796): undo with concurrent edits can leave two boards different |
| 5. Whiteboard, two peers at once | PASS | |
| 6. Undo: own edits only, each kind of edit, deleted note, element deleted by someone else | PASS | |
| **Ordinary undo, repeated** | **FAIL:** the process crashed in 7 of 11 runs when undo managers were released with `dispose()`, 0 of 8 without. Two of three full test runs also crashed | Not run |
| Undo across sessions (addition A) | PASS. Per-user undo is included (`YUndoManager`), so we would not write it | |
| 7. Presence | FAIL: none in the binding. Warning only | |
| Export to plain JSON, rebuilt in the other library (addition F) | PASS | |
| 8. Official Yjs, 200 sessions each way | PASS. NOTE: whole numbers reach JavaScript as `BigInt` | |
| 10,000 elements: new peer applies | 0.10 s (target 1 s) | |
| 10,000 elements: peer missing 100 | 2.0 ms, slowest 2.9 ms | |
| 10,000 elements: encode, size | 91 ms, 16.9 MB | |
| Updates per second, 10,000 elements | 746 (target 100) | |

Official Yjs read the updates that `yrs` 0.26 got wrong correctly in all 200 sessions, so the lost deletions are a bug in `yrs`, not in the test.

**Why A3 counts as a blocker.** The verdict rule names crafted roots, nested text, and early updates. A3 extends the first one: a kicked member can send any bytes. Loro checks a checksum first, but an attacker can compute a valid one, so the test does too. Without that step Loro looks clean at 0 of 2,000. The app process survives in Loro's case; only the open board is lost.

`yjs_dart` and `dart_crdt` were tested with the same damaged updates. They have no checksum, so their round 1 results stand.

**Moving `yrs-dart` to yrs 0.28.2** isn't a small step. It stops with 8 compile errors, including in undo, and array moves are gone from the new version. It would still fail A3.

### Presence: what it costs without Loro (addition B)

The `yrs-dart` binding has none. The Rust library underneath has one, not exposed.

| | |
|---|---|
| Size of the official Yjs version | 295 lines (measured) |
| Size of the Dart port in `yjs_dart` | 234 lines without comments (measured) |
| Cursors, who is online, and strokes in progress for Nibroom | 150 to 250 lines plus tests, 2 to 3 days (*calculated*) |

It doesn't need a CRDT: the latest value per member, and a timeout. With Loro it is included, but Nibroom must still encrypt and send the bytes itself.

### Building for each platform (addition C)

Neither library ships prebuilt binaries for native platforms. Both compile Rust on the developer's machine.

Both also contain a little C, so compiling for macOS, Linux, Android, or iOS from this Windows computer stops at the missing C compiler for that platform. The table uses each project's own CI for those.

| Platform | `loro_crdt` | `yrs-dart` |
|---|---|---|
| Windows x64 | Builds and passes here. Library alone: 3 min 41 s | Builds and runs here. Library alone: 24 to 38 s |
| macOS | CI passes: tests 10 min 14 s, example app 10 min 56 s (*read*) | No evidence |
| Linux | CI passes: tests 4 min 11 s, example app 5 min (*read*) | CI only checks the Rust code (*read*) |
| Android | CI builds the example app in 11 min 56 s (*read*) | No evidence |
| iOS | CI builds the example app in 7 min 20 s, unsigned (*read*) | No evidence |

CI times cover the whole job, not only the Rust build. CI doesn't show each processor type separately. No phone was tested.

**New contributor:** needs Rust (rustup) for either one. With empty caches and Rust already installed, clone to first passing test took 5 min 5 s for Loro. For `yrs-dart`, clone to a built library took 38 s, but plain Dart then has to load the library by hand. Later Loro runs reuse the build.

### Maintenance (addition D)

| | `loro_crdt` | `yrs-dart` |
|---|---|---|
| Activity | 5 commits, 13 to 15 October 2026 | 1 commit, 26 July 2026 |
| Releases | 0.1.0 on pub.dev | Tag v0.1.0, not on pub.dev |
| Issues and pull requests | No issues. 3 pull requests open since 15 November, no replies. One updates Loro to 1.17.1 | None |
| Author | Active on another project in December, not here | No recent public activity |
| Roadmap | None published | Presence and native library distribution are still open |
| Library underneath | Loro, active. No official Dart binding | yrs, active, part of the Yjs project |

**Treat either binding as ours to maintain.** If the author stops:
1. **Fork.** Already needed for Loro, because 0.1.0 contains the A3 bug. The binding is MIT.
2. **Write our own.** Loro's team publishes `loro-ffi`, which its other bindings use. 1 to 2 weeks (*calculated*).
3. **Switch library** through the JSON export.

### MPL-2.0 (addition E)

It is a library, not one file, and it can't be removed.

| Loro version | Libraries under MPL-2.0 or later | Needed by |
|---|---|---|
| 1.16.2 | `im`, `bitmaps`, `sized-chunks` | Loro's core |
| 1.21.3 | `imbl`, `imbl-sized-chunks` | Loro's core |

Everything else in the 1.21.3 build is under MIT, Apache-2.0, BSD, Zlib, Unicode, or Boost licenses.

**Acceptable next to Apache-2.0.** MPL-2.0 covers only its own files; Nibroom's code stays Apache-2.0. We don't modify those libraries. Released apps must include the MPL text and say where the source of those libraries is. This is a reading of the license, not legal advice.

### Leaving later (addition F)

Both libraries export elements, order, and text as plain JSON, including emoji. Each export was rebuilt in the other library with the same content. That goes one step further than planned, because it was a few lines.

What is lost: edit history, undo history, and merging with older copies. An imported board gets a new `boardId`, so everyone must move together. Whole decimals may change from `3.0` to `3`.

### Recommendation

**Loro 1.21.3 or later, through our own fork of `loro_crdt`.** This follows the agreed rule: Loro passes and `yrs-dart` fails. It depends on accepting the fork, because the published package fails A3.

| | Loro | `yrs-dart` |
|---|---|---|
| Work before use | Fork with a small update | New yrs version, the crash, presence, and app builds on every platform |
| Undo and presence | Both included | Undo only |
| Community | Smaller | Yjs is much larger |
| Saved boards | Loro's own format | Yjs format |
| Build time | Slower | Faster |

**For ADR-004**
- Check each received update before applying it to the open board, or reload the last good copy after an error. The next bug of this kind is likely.
- Offer the update to the binding's author first. That is a message outside this project, so it needs approval.
- Our CI has to build all five platforms and run this suite on each Loro update.

**Checks on the tests:** removing one update makes Loro fail all 200 convergence seeds. Tracking other people's edits in undo can't be switched on in either library, so that check wasn't possible.

**Not covered:** phones, a real network, memory use, Flutter, saved files between Loro versions, and speed on Loro 1.21.3.

**Run it again** from `spike/q1`: `CRDT=loro dart test`. For `yrs-dart`, build its library first and put it in `build/`. The updated Loro binding is not in the repo: change `=1.16.2` to `=1.21.3` twice in its `native/Cargo.toml`, and add `?` after `export_json_updates(&start, &end)` in `native/src/doc.rs`. `bin/undo_crash.dart` repeats the crash, and `attack/` sends damaged updates straight to each Rust library.

## Round 1: the pure-Dart libraries

Run on 2026-12-25, on Windows with Dart 3.14.1. Code: [`spike/q1`](../../spike/q1). Everything here is measured unless it says otherwise.

| Test | `yjs_dart` 1.1.15 | `dart_crdt` 0.4.0 |
|---|---|---|
| 3a. Unknown root text, then asked for | Fails, as expected | Pass |
| A1. Crafted update with an unknown root | Pass | Pass |
| A2. Crafted update with the wrong content in our roots | Pass | Pass |
| A3. 2,000 damaged updates | 1 left the board unusable | Pass |
| A4. Crafted sub-document | Pass | Pass |
| B. Nested text, element unknown to the receiver | Pass | Pass |
| **C1. Updates arrive before the one they need** | **Fails** | Pass |
| C2. Receiver hasn't created the roots yet | Fails, same bug as 3a | Pass |
| 1. Basic operations | Fails | Pass |
| 2. Convergence, 200 seeds | Fails on all 200 | Pass |
| 2. Convergence with undo and redo, 200 seeds | Fails on all 200 | **10 seeds end with different boards** |
| 5. Whiteboard, two peers at once | Fails | Pass |
| **6. Undo** | Fails | **Fails** |
| 7. Awareness | Pass | Pass |
| 8. Official Yjs | Single values pass; sessions fail | **Not compatible** |

**`yjs_dart` fails crash test C, so it is out under the verdict rule.** A and B passed. After C failed, the remaining tests were run once for the record, not to change the verdict.
- When two updates wait for an earlier one, applying the earlier one throws. Official Yjs reads the same bytes correctly. The cause appears to be how waiting updates are combined and stored, not the retry loop suspected below.
- **Editing in the middle of text received from someone else duplicates part of it.** Receiving "hello world" and inserting "!" at position 5 gives the wrong text. This is a basic operation for sticky notes and explains several of the failures above.
- Both are reproduced with plain library calls in `bin/min.dart`.

**`dart_crdt` fails test 6, so it is out too.**
- Undoing a move doesn't restore the old position; it removes the property.
- Undoing a delete doesn't bring the element back.
- Redoing an added element doesn't bring it back.
- After undo and redo, 10 of 200 random sessions left peers with different boards even after a full sync.
- Undo limited to `elements` and `order` misses edits inside an element, so the tests use document-wide undo, which does better.

Official Yjs passes the same undo tests (`js/undo.mjs`), so the tests are sound.

**Compatibility with official Yjs 13.6.33**
- `dart_crdt` encodes stored values in its own way. None of 11 value types could be read in either direction. Leaving it later would mean converting every saved board.
- `yjs_dart` exchanged all 11 correctly, except that a large whole number came back as a decimal.

**Other gaps in `dart_crdt`:** local edits raise no update event, so the adapter works out each update itself.

**Speed**, compiled program, 100 points per stroke, one library at a time for `dart_crdt`:

| Measure | `yjs_dart` | `dart_crdt` | Target |
|---|---|---|---|
| 1,000 elements: size | 1.6 MB | 1.8 MB | |
| 1,000 elements: encode / apply | 96 / 26 ms | 134 / 435 ms | |
| 10,000 elements: new peer applies | 0.33 s | **9.2 s** | 1 s |
| 10,000 elements: encode | 1.2 s | 1.4 s | |
| 10,000 elements: peer missing 100 | 14 ms | 134 ms | 1 s |
| Updates per second, 10,000 elements | 1,208 | **82** | 100 |
| Slowest single update | 22 ms | 213 ms | |

The `yjs_dart` times were taken while the other benchmark ran, so they may be slightly high. The update rate is how fast updates could be made and applied one after another, not a timed 100 per second. A stroke stored as a nested `Y.Array` is 2 to 6% smaller than one stored as a plain list, so size doesn't decide that for Q5.

**Checks on the tests:** dropping one update made 168 of 200 convergence seeds fail. The planned check of undo with every origin tracked wasn't possible, because no Dart library passes the undo test to begin with.

**Not covered:** phones, a real network, and memory use.

**Cost of a format change:** ADR-002's board ID and key don't depend on the CRDT library, so any member can still take over hosting. Changing library means converting saved boards. None exist before the first release.

## Before the spike

The rest of this document is the plan as it stood before the spike, with the crash tests and verdict rule added at the start of Turn 3.

Facts below come from pub.dev, GitHub, crates.io, and the packages' source, read on 2026-12-25.

## Maintenance check

| Package | Latest | Activity | Notes |
|---|---|---|---|
| [`yjs_dart`](https://pub.dev/packages/yjs_dart) | 1.1.15, 2026-02-22 | 71 commits, one author, none since the release | 12 versions in 4 days. 2 open issues. Port of Yjs 14.0.0-22, a prerelease. BSD-3-Clause |
| [`dart_crdt`](https://pub.dev/packages/dart_crdt) | 0.4.0, 2026-07-16 | 8 commits, one author | **New to this project.** Pure Dart. About 500 tests, including random convergence and out-of-order updates. API may change before 1.0. Apache-2.0 |
| [`yrs-dart`](https://github.com/terra-firma-labs/yrs-dart) | 0.1.0, 2026-07-26 | 1 public commit, one author | On GitHub only, not on pub.dev. Its README says "not recommended for production". No Awareness. Uses `yrs` 0.26; the current version is 0.28.2. MIT |
| [`loro_crdt`](https://pub.dev/packages/loro_crdt) | 0.1.0, 2026-10-15 | 5 commits, one author | Bindings to the Rust library Loro. Third party: Loro's own team publishes no Dart binding. Wraps Loro 1.16.2; the current version is 1.21.3. Has undo and presence (`EphemeralStore`). Its README reports CI on all five platforms. MIT, with MPL-2.0 libraries inside ([details](#mpl-20-addition-e)) |
| [`y_crdt`](https://pub.dev/packages/y_crdt) | 0.2.0, 2026-07-25 | Active parent project | Runs `yrs` as WebAssembly. Its runtime has an [open bug on Dart 3.14](https://github.com/juancastillo0/wasm_run/issues/81), the version used here. Ruled out |
| [`ydart`](https://pub.dev/packages/ydart) | 0.0.1, 2023-12-11 | Repository no longer exists | Ruled out |

Every usable option has a single maintainer.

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
| Test 3a fails | Decided by crash tests A, B, and C (below) |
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

## Decisions made before the spike

**Verdict rule for the crash.** A crash on a path an attacker can reach is a blocker. A crash only on a fully avoided path is a warning. A kicked member still has the old `K_b`, so crafted updates count as reachable.

- **A.** An update with an unknown root, from an untrusted sender, must not crash the app or damage the board. A2 to A4 extend this to wrong content, damaged bytes, and sub-documents.
- **B.** Text nested in an element the receiver hasn't seen must decode correctly.
- **C.** Updates that arrive early must wait, not crash.
- All pass: warning. Any fails: `yjs_dart` is out.

**Order.** Crash tests on `yjs_dart` first. If it fails, `dart_crdt` gets the rest of the day.
