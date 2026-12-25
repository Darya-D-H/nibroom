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
8. State-vector sync, both ways

The joiner confirms first, so every guess costs an attacker one counted try.

### Reconnecting
Look for the same `boardId`, then run `member` mode with `K_b`. No approval is needed. Sync only the state-vector difference.

### Host migration
Any member can host: advertise the same `boardId` with a new `sessionId`, PIN, QR code, and signing key. The others reconnect as above.

## Anti-patterns
- Syncing with a host because its `boardId` matches: anyone can copy it.

## Decisions that affect this
- ADR-002: Board identity and keys

## Open questions
- Who becomes host, and what happens when two members host at once (Q3)
- Fallback when discovery fails (Q4)
- Transport and message format (ADR-004, planned)
