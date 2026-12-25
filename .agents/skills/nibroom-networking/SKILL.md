---
name: nibroom-networking
description: Discovery, the join handshake, reconnecting, and host migration. Apply when changing mDNS records, the QR code, WebSocket messages, or how clients find and rejoin a host.
---

# nibroom-networking

## When to use
- Changing mDNS advertising or the QR code
- Adding or changing a WebSocket message
- Working on reconnecting or host migration

## Rules
- The mDNS record (`_nibroom._tcp.local`) carries `boardId`, `sessionId`, title, host name, and player count. All of it is public and can be faked. Use it to find a host, never to trust one.
- The QR code carries the address, `sessionId`, QR secret, and host public key.
- `boardId` lasts for the life of the board. `sessionId` lasts for one hosting run.
- `pin`, `qr`, and `member` modes share the same handshake code. Only the input secret and the steps after the proof differ.
- Send nothing about the board's contents before WELCOME.
- Cursors, presence, and strokes in progress are ephemeral state (`EphemeralStore`). Send them encrypted like everything else, never save them, and send them again after a reconnect. The host labels each message with its sender, and a member can only change their own state.
- Include the protocol version in the handshake, so a downgrade fails.

## Patterns
### Join handshake
1. HELLO (joiner): version, mode, nonce, and `keyId` in `member` mode
2. READY (host): `boardId`, `sessionId`, nonce
3. SHARE (joiner), then SHARE (host)
4. CONFIRM (joiner), then CONFIRM (host), with a signature in `qr` mode
5. JOIN (joiner): display name. Encrypted from here on
6. The host approves (`pin` and `qr` only)
7. WELCOME (host): `K_b` and title
8. Version-vector sync, both ways

The joiner confirms first, so every guess costs an attacker one counted try.

### Reconnecting
Look for the same `boardId`, then run `member` mode with `K_b`. No approval is needed. Sync only the version-vector difference.

### Losing the host
- Encrypted heartbeat every 5 seconds. Don't rely on WebSocket pings: they aren't encrypted, so an attacker can answer them.
- 15 seconds of silence, or a closed connection, means the host is lost. Each member decides alone. Never add a "host is dead" message.
- After 10 seconds without a verified host, offer **Host this board**. After the tap, look once more for 3 seconds, then host.

### Searching
500 ms per attempt, 16 at a time, in random order. Don't retry a host that failed its proof. Retry one that timed out, later and with a longer limit. The same limits apply to a host looking for other hosts.

### Host migration
Any member can host: advertise the same `boardId` with a new `sessionId`, PIN, QR code, and signing key. The others reconnect as above. There is no member list; `K_b` is membership.

### Two hosts with the same `boardId`
1. LINK: the higher `sessionId` connects, in `member` mode
2. HOSTING `{ sessionId, settled }`, both ways. Send it again when `settled` changes
3. SYNC, both ways
4. YIELD, then ACCEPT, if one gives way. It then sends its members MOVED `{ address, sessionId }`

- Settled means hosting for 60 seconds with at least one connected member. A linked host doesn't count as a member.
- New gives way to settled. Between two new hosts, the higher `sessionId` gives way. Two settled hosts stay linked until a person chooses.
- **A settled host never gives way automatically, whatever the other side claims.**
- If both send YIELD at once, the lower `sessionId` accepts and stays.
- Kicking while linked drops the link.

## Anti-patterns
- Syncing with a host because its `boardId` matches: anyone can copy it.
- Automatic election: it advertises a device without consent, and votes can be faked.
- Hiding or merging entries that share a `boardId` in the list of nearby boards: a fake could hide the real one.

## Decisions that affect this
- ADR-002: Board identity and keys
- ADR-003: Host migration
- ADR-004: CRDT library
- ADR-005: Canvas element model

## Open questions
- Fallback when discovery fails (Q4)
- Transport and message format (ADR-006, planned)
