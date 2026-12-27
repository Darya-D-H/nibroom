# ADR-002: Board identity and key establishment

**Status:** Accepted. The spike passed 7 of 7 tests.
**Date:** 2026-12-25

## Context
Nibroom has no server and no accounts. A board must still be recognizable after its host restarts, after another member takes over hosting, and when it is reopened from a file. New people join with a 6-digit PIN or a QR code.

The code is public, so the attacker knows the protocol and can record all network traffic. A key derived from the PIN alone could be guessed offline from one recording.

The message flow, state diagrams, and failure modes are in the [Q7 design](../design/Q7-board-identity-and-keys.md). The proof is in [`spike/q7`](../../spike/q7).

## Decision

**Identity and keys**
- `boardId` is 128 random bits. It is public and proves nothing by itself.
- `K_b`, the board key, is 256 random bits, held by the host and every approved member.
- `keyId` is the first 8 bytes of `HKDF(K_b, "nibroom/1 key-id")`. It is public.
- On a device, `K_b` is stored only in the app's private database. It leaves the device only inside the encrypted channel, to an approved member. `.nibroom` files never contain it.
- **Any approved member can host.** Holding `K_b` is what makes someone a member; hosting is not a special role.

**Handshake**
- CPace, suite CPACE-X25519-SHA512 ([draft-irtf-cfrg-cpace-21](https://datatracker.ietf.org/doc/draft-irtf-cfrg-cpace/)), with one code path and three modes: `pin`, `qr`, and `member`. Only the input secret and the steps after it differ.
- **QR code (amended 2026-12-26, [ADR-006](ADR-006-transport.md)):** it holds the address, `sessionId`, `boardId`, the QR secret, and the host's public key. `boardId` is new. With it, a member who scans the code of a new host knows that they have the key, proves `K_b`, and needs no new approval.
- New members (`pin`, `qr`) need the host's approval. `member` mode doesn't.
- Every connection gets new traffic keys, one per direction.
- **PIN limit:** 10 wrong confirmations per PIN. The host checks the limit again as each guess arrives, not only when a connection starts. Otherwise, parallel guesses get past it.
- **A failed `member` proof never syncs local work.** Otherwise, someone with an old `.nibroom` file could host it and collect the members' newer edits.

**Kicking**
- The host replaces `K_b`, sends the new one to the remaining connected members, and replaces the PIN and QR code. Members who were offline must be approved again.

**Implementation**
- CPace is built on the `cryptography` package. `X25519().sharedSecretKey(keyPair:, remotePublicKey:)` accepts any 32-byte u-coordinate as the "public key", which is how the password-derived base point is used.
- Our own code is about 180 lines: fixed-time field arithmetic (86), the Elligator2 mapping (11), and the CPace transcript, key confirmation, and zero check (81).
- The package doesn't expose its field arithmetic, so Elligator2 needs ours. It also doesn't reject an all-zero shared point, so we do.

## Consequences

**Positive**
- A recorded join gives an attacker nothing to test PIN guesses against.
- Hosting can move to any member with no key handover and no new approvals.
- Members can tell a fake host from the real board.
- The app needs no new dependency.

**Negative**
- We maintain cryptographic code.
- Members are fully trusted until kicked. Any of them can host, copy the board, or leak `K_b`.
- Kicking someone means members who were offline must be approved again.
- `.nibroom` must store CRDT state, because rebuilding a board from JSON under the same `boardId` duplicates its elements on merge. A JSON import therefore gets a new `boardId`.

**Risks**
- **Custom cryptography:** about 180 lines are our own. **Public release requires external cryptographic review. Not yet secured.** Testing with people we know can start before that (decided 2026-12-27).
- **Timing leaks:** Dart doesn't guarantee constant-time execution. The code avoids branching on secrets, but that is not a proof.
- **PIN interception:** PIN-only joins are vulnerable to an active attacker on the network who can see the PIN on the host's screen. Accepted for the MVP: `SECURITY.md` says so, and the host screen shows the QR code first.
- **Platforms:** the spike ran only on Windows, over loopback. Phones and real Wi-Fi are untested.
- **Designed but not built here:** the `.nibroom` rules. The Q4 spike has since built the limit on unproven connections (10 seconds instead of 60), the cap of 5 pending approvals, and replacing `K_b` on a kick (ADR-006).
- **CRDT:** `yjs_dart` was not exercised. The spike's "board" was a set of text lines.

**Skills updated:** `nibroom-security`, `nibroom-networking`, `nibroom-crdt`, `nibroom-testing`, `verify`, `nibroom-architecture`.

## Alternatives considered
- **SPAKE2:** needs curve point addition, which `cryptography` doesn't expose, and no Dart package was found that covers all five platforms.
- **Compare a code on both screens:** the accepted fallback if CPace fails its outside review. It also stops PIN interception, but only if people really compare the codes.
- **QR code only:** a desktop without a camera couldn't join a board hosted on a tablet.
- **Noise with a pre-shared key:** a PIN used as the key can be guessed offline.
- **A permanent identity key per device:** not needed to join, rejoin, or kick. Revisit with Q3.
