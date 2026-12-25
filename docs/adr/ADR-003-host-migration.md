# ADR-003: Host migration

**Status:** Accepted. The spike passed 7 of 7 tests.
**Date:** 2026-12-25

## Context
One device hosts a board, and the others connect to it. When the host crashes, leaves, or is suspended by its operating system, the others must be able to carry on.

ADR-002 already settled part of this. Every approved member holds the board key `K_b` and a full copy of the board, so there is nothing to hand over, and any member can host. Two questions were open: who becomes host, and what happens when two members host at once.

The attacker knows the protocol, can use the network, and may be an approved member. State diagrams and failure modes are in the [Q3 design](../design/Q3-host-migration.md). The proof is in [`spike/q3`](../../spike/q3).

## Decision

**Tap to host, with no automatic election.** Members keep drawing on their own copies until someone taps **Host this board**.
- The spec requires consent before a device is advertised (Section 3.5).
- Votes can be faked, because members have no permanent identity.
- Nothing is lost by waiting.
- A device may be unable to host, because of a firewall or a locked phone. A person can choose a better one.

**Detecting that the host is gone**
- The host sends an encrypted heartbeat every 5 seconds. WebSocket pings are not encrypted, so an attacker in the middle could answer them and hide the loss.
- 15 seconds of silence, or a closed connection, means the host is lost. Each member decides this alone; there is no "host is dead" message.
- After 10 seconds without a verified host, the app offers **Host this board**. After the tap, it takes one last look for 3 seconds before hosting.

**Searching**
- 500 ms per attempt, 16 at a time, for members looking for a host and for hosts looking for other hosts.
- A host that fails its proof is not tried again. One that only times out is tried again later with a longer limit, so a slow but real host is never skipped for good.

**Two hosts with the same `boardId`**
- They connect in `member` mode, exchange `HOSTING { sessionId, settled }`, and sync.
- A host is **settled** once it has hosted for 60 seconds and has at least one connected member. A linked host doesn't count as a member; otherwise, two empty hosts would settle each other.

| This host | Other host | Result |
|---|---|---|
| New | Settled | This host gives way |
| New | New | The higher `sessionId` gives way |
| Settled | New | This host stays |
| Settled | Settled | Both stay, linked. Each host user is told and may choose to give way |

- Giving way is confirmed with `YIELD` and `ACCEPT`. If both send `YIELD` at once, the lower `sessionId` accepts and stays.

**The safety rule: a settled host never gives way automatically, whatever the other side claims.** Without it, any member could advertise the same board, win the tie-break, and kick the real host.

**Kicking**
- Kicking while linked drops the link. The new `K_b` goes only to the kicking host's own members.
- **Invariant:** replacing `K_b` must complete before any new connection is admitted. A connection whose handshake began under the old key is closed and never receives the new one.

**Two ways out (amended 2026-12-26, [ADR-006](ADR-006-transport.md))**

| | Host with a new key | Save a copy |
|---|---|---|
| Use it to | Leave a rogue host | Repair boards that differ |
| `boardId` | Stays | New |
| `K_b` | New, so the rogue host is kept out of future traffic | New |
| Boards that differ | **Still differ** | Repaired: a new board from your own view |
| The others | Must be approved again | Must join the new board and be approved |

**What is not kept**
- No member list. `K_b` is membership; the host knows only its current connections, for the presence sidebar.
- No handover of snapshots. A new host starts from its own copy (ADR-007).

## Consequences

**Positive**
- Any member can rescue a board with one tap, and no approvals are repeated.
- Nobody can force a migration by claiming that the host is dead.
- Edits made on both sides of a network split merge when the hosts meet.

**Negative**
- Live collaboration pauses until someone taps.
- Two settled hosts can stay linked until a person chooses.
- If the host crashes while its own user is drawing, the unfinished stroke is lost. This follows from committing strokes on pointer-up; it is not a bug.

**Risks**
- **Kicked members keep the old `K_b`.** Kicking does not immediately protect members who were offline during the kick. If the kicked member hosts the board, those members trust them and sync their work. Nothing prevents this yet; a planned warning appears only once they meet a host with the new key. Revisit before kicking ships in v0.2.
- **A member who hosts after a real failure can stall or hide edits.** The way out is **Host with a new key**, or **Save a copy** if boards already differ.
- **Not built yet:** **Host with a new key**, the warning about two different keys, and the 10-second wait before the offer.
- **Fake advertisements** slow the search but can't stop it. Measured: 10.5 seconds with 500 fakes and the real host tried last. Calculated for fakes that never answer: about 16 seconds for 500 and 31 for 1,000.
- **Slow hosts:** 30 members reconnecting at once each got in within 130 ms on a desktop, over loopback. A phone will be slower.
- **Images** that only one device had are missing until that device returns. Downloading images when they appear makes this less likely (`nibroom-crdt`).
- **Kick during a handshake:** the spike found that a member kicked while reconnecting could receive the new key. It is fixed and tested; the invariant above must hold in the real code.
- **Loop protection** needs three hosts to test. The first test used two and passed even with the protection removed.
- **Coverage:** the spike ran only on Windows, with a stand-in for mDNS and shortened times, including the settle time. Phones, real Wi-Fi, images, and a real CRDT are untested.

**Skills updated:** `nibroom-networking`, `nibroom-security`, `nibroom-crdt`, `nibroom-testing`, `verify`, `nibroom-architecture`.

## Alternatives considered
- **Automatic election by lowest ID:** advertises a device without consent, and an attacker can pick a low ID.
- **Majority vote (as in Raft):** votes can be faked without identities, and it fails for two-person boards.
- **The host names a successor in advance:** works only when the host leaves on purpose, and the successor may be offline.
- **The newest host always wins:** makes taking over a live board trivial.
