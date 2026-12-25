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

## Patterns
### Attack proxy
Put a WebSocket proxy between joiner and host that can alter, repeat, replace, or record frames. See `proxy` in `spike/q7/test/handshake_test.dart`.

### Mutation check
For each security-critical protection, remove it in a throwaway copy and confirm that a test fails. If nothing fails, the protection is untested. A copy that doesn't compile proves nothing, so read the failure. In the Q7 spike, this covered the zero-share check, nonce counter, PIN limit, host confirmation, QR signature, and host approval.

### The seven Q7 spike tests
All are in `spike/q7/test/`.
1. CPace matches the published vectors and refuses low-order shares
2. The right PIN waits for approval; a wrong PIN is refused
3. Ten wrong PINs pause PIN joining, even in parallel
4. A member hosts after the first host dies; others rejoin without approval
5. A fake host with a copied `boardId` gets none of the text
6. A QR join with the wrong host signing key is refused
7. An altered or replayed frame closes the connection

### Convergence property test (not written yet)
Apply the same random edits to several documents in different orders, then check that the final states are identical. First needed for the CRDT spike.

## Anti-patterns
- Testing both sides of the handshake only against each other: matching mistakes on both sides pass.

## Decisions that affect this
- ADR-001: Application stack. The CRDT choice depends on the convergence test at the Phase 0 gate. It also records the license of Dart's `test` package (development only).
- ADR-002: Board identity and keys. The spike tests are its evidence.

## Open questions
- Fault injection (`toxiproxy` or `tc netem`): set up with the first sync spike
- Pen test matrix: iPad, Galaxy Tab, Surface, Wacom (with the pen spike)
- Platform smoke checklist: build, launch, draw, join (with the first Flutter build)
