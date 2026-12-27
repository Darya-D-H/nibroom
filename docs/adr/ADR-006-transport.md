# ADR-006: Transport and discovery

**Status:** Accepted. The Q4 spike passed: 64 of 64 tests, and each of 16 defenses was removed once to confirm that a test fails.
**Date:** 2026-12-26

## Context
Members connect to one host on the local network (ADR-003). Everything they send must be private, arrive in order, and never let one member stop the board for the others. Joining must also work on networks that block discovery.

The attacker has the source, can use the network, and may be an approved member or the host. Message numbers, diagrams, and failure modes are in the [Q4 design](../design/Q4-transport-and-discovery.md). The proof is in [`spike/q4`](../../spike/q4).

**Labels:** *measured* means on one Windows desktop, over local connections. *Calculated* and *reported* are marked. "Designed" means not built yet.

## Decision

### Connection
- **One WebSocket per member,** to the host. Compression is off, and upgrade requests with an `Origin` header are refused, so web pages can't connect.
- **AES-256-GCM,** with one key per direction, derived with HKDF from the CPace result (ADR-002).
- **Frame:** `version | type | payload`, encrypted as a whole.
- **Sequence numbers** count per direction and are never sent, because the count is the nonce. A replayed, dropped, or reordered frame fails to decrypt and closes the connection.
- **Heartbeat:** encrypted, every 5 seconds. 15 seconds without a valid frame means the other side is gone. **WebSocket PING/PONG is not used:** the app never sends pings. Dart answers a ping by itself, but that never counts as a sign of life.

### Messages

| Group | Types |
|---|---|
| Handshake | HELLO, READY, REFUSED, SHARE, CONFIRM, then encrypted: JOIN, WELCOME, DENIED |
| Sync | VERSION (version vector), SYNC (a large update in parts), UPDATE (one live edit) |
| Comparison | STATE_HASH |
| Presence | EPHEMERAL. Cursors and selections are keys inside it. MEMBERS lists names |
| Connection | HEARTBEAT, BYE (stopped, leaving, kicked) |
| Host migration | HOSTING, YIELD, ACCEPT, MOVED |
| Kick | BYE "kicked" to one member, KEY_ROTATE to the others |
| Images (v0.2) | ASSET_REQUEST, ASSET_CHUNK (the last one says so), ASSET_MISSING. Only the numbers are reserved |

- **No SNAPSHOT message.** Snapshots are twice the size (ADR-005), and their list of edits can be forged. They are refused wherever they appear.
- **Unknown types** are ignored after WELCOME, and close the connection before it.

### Limits

| Limit | Value | When exceeded |
|---|---|---|
| Frame, image chunks included | 64 KB | Close |
| Frames and bytes per connection | 200/s and 2 MB/s | The host **reads more slowly**. It doesn't disconnect |
| Updates waiting for a slow member | 4 MB | Dropped, then sent together as one sync |
| Socket takes no frame | 30 s | Disconnect |
| Proving the PIN, QR secret, or key | 10 s in total | Disconnect |
| First sync without progress | 10 s | Disconnect |
| Unproven connections | 32 | The oldest one is closed |

**How many people:**

| Number | Counts |
|---|---|
| **16** | People on the board, **including the host** |
| **5** | People waiting for approval |
| **21** | People altogether: admitted and waiting |
| **20** | Connections at the host for them, because the host doesn't connect to itself |
| **32** | Connections that haven't proven a PIN or key yet, counted separately |

The limit is checked again on approval. 16 is provisional until phones are tested.

### Peer ids
There is **one id, Loro's peer id**. It names the author of an edit and identifies the connection.

- When a board opens, the device creates a random 16-byte token. The peer id is 62 bits of its SHA-256. Both exist **only in memory, until the board closes**. This keeps ADR-007's rule: a fresh id each time.
- JOIN carries the id and the token, and the host checks them. Nobody can claim an id without its token, even while its owner is offline.
- **Reconnecting while the board stays open** uses the same id, and the new connection replaces the old one. After closing and reopening the board, the device has a new id, and the host sees a new connection.
- New edits under the id of the host or another connected member get the sender disconnected.

**No permanent device id.**
- It would let a host recognize a device across separate boards, and so track it. For an app without internet, accounts, or cloud, that would be a step back in privacy.
- Boards are isolated from each other. If v0.2 or later wants to remember a device, for example to approve it automatically, that must be opt-in.
- Nothing in v0.1 needs it. Reconnecting to an open board works with the id in memory. A fresh id after reopening is also what prevents boards from differing silently (ADR-007).

### Comparing boards
- Each member compares a hash of the board's content with **its host only**: after each sync, and after 2 quiet seconds, at most every 30 seconds.
- **Transient:** the versions differ, so one side is only behind. Sync first. No alert.
- **Persistent:** the versions are equal and the hashes differ. Syncing can't fix this. Alert: "Your board differs from the host's." The user takes the host's copy or saves their own.

### Large operations
**Rule: large operations must not delay other members' small edits beyond 0.2 s.** Move them off the path that passes on edits, and don't let small edits wait behind a backlog. This is a target. The spike misses it (see Risks), and nothing runs in the background yet.

### Discovery
- **mDNS:** `_nibroom._tcp` with a TXT record: `v` protocol version, `b` `boardId`, `s` `sessionId`, `t` title, `h` host name, `n` number of people. All of it is public and can be faked. (Designed.)
- **QR code:** addresses with port, `sessionId`, `boardId`, secret, host public key. This amends ADR-002. A member who scans it proves `K_b` and needs no approval.
- **Fallbacks:** the host can't notice that discovery failed, so its screen always shows all of them, in this order: QR code, address and PIN, "Can't connect?" with written hotspot steps.
- **The joiner** gets different messages for a host that can't be reached, one that is gone, and one that doesn't answer.
- **Stop** ends the session: the last edits go out, then BYE. Members know at once, keep their copy, and can host.
- **"Visible on LAN"** shows starting, visible, hosting but not listed, paused without a network, and stopping. (Designed; only Stop is tested.)

## Results

| Test | Result |
|---|---|
| Suites Q7, Q3, Q5, Q10 | Still pass |
| Sync after a disconnect | 324 bytes instead of 107,068 (99.7% less), no new approval (measured) |
| Transient mismatch | Fixed by syncing, no alert |
| Persistent mismatch | Alert, and both choices work |
| Lying host | **No alert.** Known limitation in v0.1 |
| 320 random sessions | No false alarm |
| Malformed, oversized, replayed frames | Closed or dropped. The host never crashed |
| Flood | Slowed down, not disconnected. Another member's edits took 77 ms at worst (measured) |
| Frozen host | Noticed after 15.0 s (measured) |
| Host migration, kick | One host left, no edit lost, the kicked member stays out |
| Claiming someone's peer id | Refused in the handshake |
| QR code, address, Stop | Work. A member who scans needs no approval |
| `asset` field | Arrives. No image data is sent |

**Seven bugs found and fixed**
1. An empty board raised a false alarm.
2. A big edit was sent twice when a comparison fell into it.
3. A frozen host was noticed after 20 seconds instead of 15.
4. Two people approved at the same moment could both take the last place.
5. A member who never reads could not be disconnected.
6. A member who added 40 MB sent the same data again and again, and the board got stuck. Found while writing this ADR.
7. A first sync that took longer than 10 seconds was cut off, so a big board could never be joined over slow Wi-Fi. Found the same way.

## Consequences

**Positive**
- One encrypted connection carries everything.
- A slow or flooding member mostly slows itself.
- Joining works without discovery, as long as devices can reach each other.

**Negative**
- The host passes on all traffic, which limits the number of people.
- A member who takes in or sends a lot of data is behind until it has arrived. Their own small edits wait too.

**Risks**
- **The 0.2 s target for small edits is not met.** The worst case during a large load, 4.1 s, is about 20 times the target (measured):

  | While this happens | Another member's edit took up to |
  |---|---|
  | The host adds 40 MB | 2.1 to 4.1 s |
  | A member adds 40 MB | 1.8 to 2.5 s |
  | Someone joins a 10.8 MB board | 0.61 s |
  | Just after 40 MB have arrived | 0.57 s |

  Background work may not be enough. Two causes are likely, and we haven't separated them: the host is busy, or the edit waits behind the backlog. Background work fixes only the first.

  **Phase 2 work:** separate the causes, then try batching updates, sending small edits before the backlog, and slowing down large syncs.
- **Memory while editing:** the host used about 300 MB **more** than before after 1,000 edits of 40 KB, made on the host, 40 MB in total (measured). That is about 7.5 times the size of the edits (calculated). The ratio isn't fixed: runs ranged from 150 to 370 MB, and 80 MB of edits took 316 to 533 MB, or 4 to 7 times. The app's memory before the edits, about 20 MB, isn't included. The cause isn't known. What this means for the size limits is in ADR-007.
- **A lying host isn't noticed** until someone else hosts. `SECURITY.md` says so.
- **Edits under an offline member's id get in.** The host must accept them, because members pass on each other's old edits. The comparison reports it when the owner returns.
- **A hostile host receives its members' tokens** and could use one at another host while that board is open.
- **iPhone hotspots, for the v0.3 mesh:** [others report](https://developer.apple.com/forums/thread/773086) that devices on an iOS 18 hotspot can't reach each other. We haven't tested it. If true, a mesh can't work there. Sending through the host is unaffected.
- **The spike gives a person too little time to approve someone.** The joiner stops after 10 seconds, and that includes the wait for approval, which should last up to 60 (ADR-002). Found with the Phase 0 demo, which works around it with one longer limit. The app needs two limits: 10 seconds to prove the secret, then 60 for the approval.
- **Not tested:** mDNS, phones, real Wi-Fi, hotspots, mesh, cameras, and permission dialogs.

## Alternatives considered
- **Passing hashes between members:** the host could fake them, because members have no identity of their own. Rejected.
- **The host publishes checkpoints:** it can lie about its own hash just as well. Rejected.
- **A signed log that proves what each member was sent:** needs member keys that people check in person. Not before v0.3.
- **256 KB frames:** encrypting one blocks the app for about 17 ms (measured). Rejected.
- **Turning on the hotspot from the app:** impossible on iOS, and extra code and a permission on Android. Written steps work everywhere. Rejected.
- **A permanent peer id per device:** lets hosts track a device across boards. Rejected as a default.
- **A new peer id per connection:** a reconnecting device would look like a new one. Rejected.
- **HTTP/2, QUIC, or our own protocol over TCP:** WebSocket is enough and already in the stack. Rejected.
