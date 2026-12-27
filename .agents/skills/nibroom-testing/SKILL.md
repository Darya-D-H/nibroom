---
name: nibroom-testing
description: How Nibroom is tested. Apply when writing or changing a test, a spike, or anything that touches the join handshake or sync.
---

# nibroom-testing

## When to use
- Writing or changing a test
- Building a spike
- Changing the join handshake, encryption, or sync

## Rules
- Test cryptographic code against published test vectors first, including the inputs it must refuse.
- Run the host as a separate process. Connect over a real socket, not a mock.
- When a test expects a refusal, check the reason. Otherwise, a broken connection passes as a security check.
- Give every attack test a control: the same path without the attack must work.
- When testing that data doesn't leak, inspect what was sent, not only what the receiver reports.
- Send PIN guesses in parallel as well as one by one.
- **Never write a passing test for wrong behavior.** State the right behavior, tag the test `known-issue`, and skip it in `dart_test.yaml` with a link to the ADR that accepts it. Example: `spike/q5`.

- **A test change verified only against saved results is not a verified change until it's actually run.** Say so in the report, and name the tests.
- Label every number as measured or calculated. If it depends on the computer, say so, and repeat an older measurement on the same day before comparing. Example: loading 50,000 elements took 0.9 s in Q5 and 1.0 to 1.9 s in Q10, on the same computer.

## Patterns
### Attack proxy
Put a WebSocket proxy between joiner and host that can alter, repeat, replace, or record frames. See `proxy` in `spike/q7/test/handshake_test.dart`.

### Mutation check
For each security-critical protection, remove it in a throwaway copy and confirm that a test fails. If nothing fails, the protection is untested. A copy that doesn't compile proves nothing, so read the failure. In the Q3 spike, this check exposed a loop test that passed with the protection removed. In the Q7 spike, this covered the zero-share check, nonce counter, PIN limit, host confirmation, QR signature, and host approval.

### The seven Q7 spike tests
All are in `spike/q7/test/`.
1. CPace matches the published vectors and refuses low-order shares
2. The right PIN waits for approval; a wrong PIN is refused
3. Ten wrong PINs pause PIN joining, even in parallel
4. A member hosts after the first host dies; others rejoin without approval
5. A fake host with a copied `boardId` gets none of the text
6. A QR join with the wrong host signing key is refused
7. An altered or replayed frame closes the connection

### The seven Q3 spike tests
All are in `spike/q3/test/`.
1. The host dies: nobody takes over until a person taps, and no line is lost
2. A frozen host is replaced, then gives way when it wakes
3. Two members host at the same moment, 20 times: one is left
4. A lying member can't push a settled host aside
5. Three settled hosts stay linked, share lines, and don't loop
6. Kicking while linked drops the link and keeps the new key inside
7. The real host is found behind 500 fakes in under 30 seconds (expect 10 to 16), and no fake receives any board data

### Fake network
The `Network` class in the Q3 test stands in for mDNS. It can split devices into groups, and it keeps listing dead hosts, as mDNS caches do.

### The Q1 spike tests
All are in `spike/q1/test/`. `CRDT` selects the library; the default is Loro.
- **Convergence:** three boards make random edits, and a fourth receives every update shuffled, some twice. All must be equal, for 200 fixed seeds. A second run mixes in undo and redo.
- **Damaged updates:** 2,000 updates with random bytes changed. The board must still work after each. Recompute Loro's checksum after changing bytes, as an attacker would. Otherwise, the checksum rejects everything and the test proves nothing.
- **Crafted updates:** unknown root, wrong content in our roots, a sub-document, nested text, and updates that arrive early.
- **Undo:** each kind of edit, own edits only, across boards that sync in between, and after saving and reopening.
- **Ephemeral presence** (`EphemeralStore`): arrives, is not in the board data, and works after a reconnect.
- **JSON export:** rebuild a board from it and compare.

Mutation check: `BREAK=drop` removes one update, and convergence must fail.

What failure looked like in the rejected libraries: `yrs-dart` brought deleted elements back only when updates were shuffled, so a test with updates in order passes. Its undo crashed the whole process only in some runs, so repeat such tests.

### The Q5 spike tests
All are in `spike/q5/test/`: 62 tests, one of them skipped as a known issue.
- **A, concurrent edits:** both peer orders and both delivery orders
- **B, convergence:** 200 random sessions, and 200 more with undo and redo. Every letter typed is unique, so a lost or doubled one shows up
- **C, undo; D, z-order; E, text; F, unknown types and fields; I, both delete**
- **G, ephemeral state:** wrong clocks, and a draft stroke that is visible exactly once at every step
- **H, size:** `bin/size.dart`, not part of `dart test`
- Hostile values, JSON export, and one test over the Q7 connection

Mutation checks: `BREAK=remove` really removes elements, and `BREAK=onecommit` creates them in one commit. Both must make tests fail.

The test for deeply nested values is in the fork: `packages/loro_crdt/test/nested_values_test.dart`.

### Killing the app during writes
Start a compiled program that saves and compacts, and prints a line after each save. Kill it at a random moment, reopen the database, and compare with what it reported as saved. Aim half of the kills at compaction; otherwise, few hit it. See `spike/q10/test/kill_test.dart` (200 kills).

### The Q10 spike tests
All are in `spike/q10/test/`: 65 tests, 4 of them with 50 kills each. Groups A to H follow the plan in `docs/design/Q10-persistence.md`. Keep these as regression tests in the app:
- A lost save, then a new edit: both boards end up equal. A second test proves that a reused peer id makes them differ
- A database from a newer app is refused and unchanged
- Hostile elements can't block "Save a copy", and an element that fails is skipped and reported
- A damaged newest snapshot: the last verified one is used, and compaction keeps it

Mutation checks: `BREAK=peer`, `gap`, `seq`, `keep`, `abort`, and `order` each break one rule, and tests must fail. `order` needs the kill tests.

Times and sizes: `bin/size.dart`, not part of `dart test`.

### The Q4 spike tests
All are in `spike/q4/test/`: 64 tests. Keep these as regression tests in the app:
- **Empty board:** two empty boards never raise an alarm. 320 random sessions with undo and disconnects check the same
- **Transient mismatch:** a host that opened an old copy. Syncing fixes it, no alert
- **Persistent mismatch:** different content under equal versions. The alert must appear
- **Lying host:** no alert until an honest member hosts. This records a documented limitation (ADR-006), not a bug, so it is not skipped
- **Peer ids:** C claims A's id and is refused; C sends edits as A and is disconnected; edits as an offline member get in and are reported later
- **Flood:** the flooding member stays connected, and others' edits arrive within 0.2 s
- **Large loads:** 40 MB from the host and from a member arrive once, and the board doesn't get stuck. These tests print the delays and don't check them against 0.2 s, because the target isn't reached yet
- **Memory:** prints how much the host's memory grows. 40 MB of edits took about 300 MB (measured, 150 to 370 MB)

Mutation checks: 16 defenses. `WITHOUT=<name>` removes one, and a test must fail: `counter`, `size`, `origin`, `queue`, `slow`, `silence`, `stuck`, `owner`, `claim`, `hash`, `eager`, `busy`, `roots`, `cap`, `again`, `patience`.

### The pen spike tests
All are in `spike/pen/test/`: 12 logic tests, and 9 that run the real app with a simulated pen. Keep these as regression tests in the app:
- **Fallback:** the unfixed Stylet must trigger the warning, and the fixed one must not, for every kind of pen
- **Fast curves:** every point arrives, also while Dart is blocked. Flutter's own events must lose points in the same test, or it proves nothing
- **First ink:** 95% within 3 frames + 5 ms, on an empty board and with 500 strokes

**Pen tests take over the screen.** Before running them, ask the user first. Check for full-screen apps before each step. Do not run them while the user is actively using the computer.

**Simulated pen input is not sandboxed.** It can move the mouse outside the test window and affect other apps, such as selections in an editor or a full-screen game. Runtime position checks help but don't eliminate the risk. Ask before running.

The position check is in `spike/pen/lib/fake_pen.dart`: the pen must hover over our own window before it touches anything.

## Anti-patterns
- Measuring a delay after a load and reporting it as the delay during it. The Q4 spike first did this: 0.57 s after, up to 4.1 s during.
- Testing loops with two hosts: two linked hosts form a line, which can't loop. Use three.
- Testing both sides of the handshake only against each other: matching mistakes on both sides pass.

## Decisions that affect this
- ADR-001: Application stack. The pen tests are its evidence for pen input. It also records the license of Dart's `test` package (development only).
- ADR-002: Board identity and keys. The Q7 tests are its evidence.
- ADR-003: Host migration. The Q3 tests are its evidence.
- ADR-004: CRDT library. The Q1 tests are its evidence.
- ADR-005: Canvas element model. The Q5 tests are its evidence.
- ADR-006: Transport and discovery. The Q4 tests are its evidence.
- ADR-007: Persistence. The Q10 tests are its evidence.

## Open questions
- Adversarial damaged updates: updates built with detailed knowledge of Loro's format (v0.2)
- Windows ↔ Android over a real local network, without internet or mocks: the first item of Phase 1
- Fault injection (`toxiproxy` or `tc netem`): set up with the first sync spike
- Real pen tests for v0.1 (Phase 2 exit): S Pen on a Galaxy Tab S9, and a Surface Pen or Wacom on Windows if available. Every later platform tests its own pen before its release
- Platform smoke checklist: build, launch, draw, join (with the first Flutter build)
