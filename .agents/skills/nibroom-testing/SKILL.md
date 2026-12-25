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

### Security test list
Wrong PIN, PIN limit, replayed frame, altered frame (both directions), fake host with a copied `boardId`, wrong host signature in a QR join, low-order key share. All are in `spike/q7/test/`.

### Convergence property test (not written yet)
Apply the same random edits to several documents in different orders, then check that the final states are identical. First needed for the CRDT spike.

## Anti-patterns
- Testing both sides of the handshake only against each other: matching mistakes on both sides pass.

## Decisions that affect this
- ADR-001: Application stack. The CRDT choice depends on the convergence test at the Phase 0 gate.

## Open questions
- Fault injection (`toxiproxy` or `tc netem`): set up with the first sync spike
- Pen test matrix: iPad, Galaxy Tab, Surface, Wacom (with the pen spike)
- Platform smoke checklist: build, launch, draw, join (with the first Flutter build)
