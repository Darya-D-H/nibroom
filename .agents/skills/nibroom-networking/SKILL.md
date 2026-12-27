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
- The mDNS record (`_nibroom._tcp.local`) carries `v` protocol version, `b` `boardId`, `s` `sessionId`, `t` title, `h` host name, and `n` player count. All of it is public and can be faked. Use it to find a host, never to trust one.
- The QR code carries the address, `sessionId`, `boardId`, QR secret, and host public key. `boardId` lets a member rejoin through a scan without a new approval.
- `boardId` lasts for the life of the board. `sessionId` lasts for one hosting run.
- `pin`, `qr`, and `member` modes share the same handshake code. Only the input secret and the steps after the proof differ.
- Send nothing about the board's contents before WELCOME.
- Cursors, presence, and strokes in progress are ephemeral state (`EphemeralStore`). Send them encrypted like everything else, never save them, and send them again after a reconnect. The host labels each message with its sender, and a member can only change their own state.
- Include the protocol version in the handshake, so a downgrade fails.

**Transport (ADR-006)**
- One WebSocket per member. Compression off. Refuse requests with an `Origin` header.
- Frame: `version | type | payload`, encrypted as a whole, 64 KB at most, image chunks included. Larger data travels in parts.
- Sequence numbers count per direction and are never sent. A replayed, dropped, or reordered frame fails to decrypt: close the connection.
- Above 200 frames or 2 MB per second on a connection, the host **reads more slowly**. Never disconnect for it.
- Refuse Loro snapshots on the wire; send updates only.
- Ignore unknown types after WELCOME. Before it, close.
- **Never use `WebSocket.add` for board data.** One queue per connection feeds `addStream`, so a slow member can't fill the memory. Small messages go before large syncs.
- **Don't answer a VERSION with another sync while one is still going out.** Repeated syncs fill the connection faster than it empties, and the board gets stuck.
- Time limits on a first sync count time **without progress**, never the total. A big board on slow Wi-Fi takes longer than 10 seconds.
- Keep the TCP socket. Dart can't close a WebSocket while the queue feeds it, so destroy the socket after 1 second.
- Disconnect a member whose socket takes no frame for 30 seconds.

**Large operations must not block small edits.** When the host processes a large update, it must not delay other members' edits beyond the **0.2 s target**. Move large operations off the relay path, and don't let small edits wait behind a backlog. Measured in the Q4 spike without background work: up to 4.1 s while 40 MB were being added, 0.57 s just after, and 0.61 s while someone joined a 10.8 MB board. The target is a rule, not a result: nothing runs in the background yet. Background work may not be enough, because edits probably also wait behind the backlog. Phase 2: separate the causes, then try batching updates, sending small edits first, and slowing down large syncs.

**Peer id**
- There is one id: Loro's peer id. It is 62 bits of the SHA-256 of a random token, made each time a board opens and kept only in memory. JOIN carries both, and the host checks them.
- The same token again means the same device reconnecting: replace its old connection. After reopening the board, the device has a new id.
- Never save the token, and never derive the id from something permanent. That would break the rule about fresh ids in `nibroom-crdt`, and let hosts track a device across boards. Remembering a device in a later version must be opt-in.

**How many**
- 16 people including the host, plus 5 waiting for approval: 21 people, and 20 connections at the host. Up to 32 unproven connections are counted separately. Check the limit again on approval.

**Comparing boards**
- The member sends STATE_HASH to the host only: after each sync, and after 2 quiet seconds, at most every 30 seconds.
- Versions differ: sync, no alert. Versions equal and hashes differ: alert "Your board differs from the host's", and offer to take the host's copy or save one's own.

**When discovery fails**
- The host can't notice it. Its screen always shows the QR code, then address and PIN, then "Can't connect?" with written hotspot steps.
- Port 47800, or any free one if it is taken. Show the port only if it differs.
- The joiner gets different messages for "can't be reached", "no longer hosted here", and "isn't responding". An empty list never says that discovery is blocked, because we can't know.
- "Visible on LAN" always shows the current state. **Stop** sends the last edits, then BYE. Members know at once, keep their copy, and can host.
- v0.3 mesh: others report that devices on an iOS 18 hotspot can't reach each other. Not tested by us. Sending through the host is unaffected.

## Patterns
### Message types
- **Handshake:** HELLO, READY, REFUSED, SHARE, CONFIRM, JOIN, WELCOME, DENIED
- **Sync:** VERSION, SYNC, UPDATE. **Comparison:** STATE_HASH
- **Presence:** EPHEMERAL (cursors and selections are keys inside it), MEMBERS
- **Connection:** HEARTBEAT, BYE
- **Migration:** HOSTING, YIELD, ACCEPT, MOVED
- **Kick:** BYE "kicked", then KEY_ROTATE to the others
- **Images (v0.2):** ASSET_REQUEST, ASSET_CHUNK (the last one says so), ASSET_MISSING

Numbers and payloads: `docs/design/Q4-transport-and-discovery.md`, section B.

### Join handshake
1. HELLO (joiner): version, mode, nonce, and `keyId` in `member` mode
2. READY (host): `boardId`, `sessionId`, nonce
3. SHARE (joiner), then SHARE (host)
4. CONFIRM (joiner), then CONFIRM (host), with a signature in `qr` mode
5. JOIN (joiner): display name, peer id, and its token. Encrypted from here on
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
- ADR-006: Transport and discovery
- ADR-007: Persistence. It has the memory figures behind the size limits

## Open questions
- Real mDNS, phones, Wi-Fi, and hotspots: nothing has been tested there yet. Phase 1 starts with a real Windows ↔ Android test, without internet or mocks
- Two limits when joining: 10 seconds to prove the secret, then 60 for a person's approval. The Q4 spike has one limit of 10 seconds for both, so don't copy it (ADR-006)
- What delays small edits during a large load: a busy host, or waiting behind the backlog
