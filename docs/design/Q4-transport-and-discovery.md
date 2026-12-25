# Q4: Transport and discovery

**Status:** Draft. The transport decisions will be recorded as ADR-006 (planned).
**Assumes:** the attacker has this document, the source, and access to the network, and may be an approved member or the host. See [threat-model.md](../threat-model.md).

The spike has run: see [H](#h-spike-results). "Measured" means run on one Windows desktop, so other computers will differ. "Calculated", "reported", and "guess" are marked. Nothing was tried on phones or real Wi-Fi.

## Answers

| Question | Answer |
|---|---|
| 1. State-hash comparison? | Yes, with two changes. Each member compares with **its host only**, not with everyone. And it **can't catch a host that lies about the hashes**. See [E](#e-noticing-boards-that-differ) |
| 2. Size limits | 64 KB per frame, for everything. Bigger things travel in parts, image chunks included |
| 3. Rate limit | Per connection: 200 frames and 2 MB per second. Over the limit, the host **reads more slowly**; it doesn't disconnect |
| 4. Fallback order | The host can't notice that discovery failed, so its screen always shows everything: QR code first, then address and PIN, then "Can't connect?" with the hotspot steps |
| 5. Stop button | Ends the session: tell members, then disconnect. Everyone keeps their copy, and any of them can host |
| 6. Is a check after each sync enough? | Almost. Also compare after 2 quiet seconds, at most every 30 seconds. It is the same message plus a timer, and members can stay connected for hours without another sync |

## A. Discovery

### What the host advertises

Service `_nibroom._tcp`, with the port in the SRV record. TXT record:

| Key | Value | Limit |
|---|---|---|
| `v` | Protocol version | `1` |
| `b` | `boardId`, base64url | 22 characters |
| `s` | `sessionId`, base64url | 22 characters |
| `t` | Board title | 64 bytes, cut at a whole character |
| `h` | Host name | 32 bytes, same |
| `n` | Number of people | 2 digits |

About 160 bytes (calculated). [RFC 6763](https://www.rfc-editor.org/rfc/rfc6763.txt) recommends 200 or less.

- **Everything here is public and can be faked.** The host screen says that the title is visible to everyone on the network.
- **Treat it as untrusted text:** check lengths, drop control and text-direction characters, and ignore records that don't fit.
- **The number of people is approximate.** `bonsoir` 7.1.6 has `start` and `stop` but no update, so a new number means advertising again. Do that at most every 30 seconds. If the entry flickers on phones, drop `n`.

### What the joiner sees

A list with title, host name, and number of people. Entries with the same `boardId` are never merged or hidden, because a fake could hide the real one. Boards this device already has the key for are marked "You're a member" only **after** the proof succeeds.

**Scan QR code** and **Enter address** are always visible under the list, not only after a failure.

### Fallback 1: address

- The host binds to port **47800**, which is not in the IANA list today. If it is taken, the system picks another.
- The host screen shows `192.168.1.20`, and adds `:port` only if it isn't 47800. The joiner types the address and then the PIN.
- Addresses come from `NetworkInterface.list()`: private IPv4 addresses, Wi-Fi first, at most three. When they change, update the screen, the QR code, and the advertisement. `sessionId` stays the same.
- This uses `pin` mode, so it has that mode's known weakness: someone who can see the PIN can intercept the join (ADR-002). The QR code doesn't.
- If READY names a board this device already has the key for, the app starts over in `member` mode.

### Fallback 2: QR code

`NIBROOM1:` followed by base32 of:

| Field | Bytes |
|---|---|
| Number of addresses, then each IPv4 address | 1 + up to 12 |
| Port | 2 |
| `boardId` | 16 |
| `sessionId` | 16 |
| QR secret | 16 |
| Host public key | 32 |

At most 95 bytes, so about 161 characters: a QR code of 45 × 45 squares (calculated).

- **`boardId` is new compared to ADR-002 (accepted, amendment in Turn 4).** A member scans, both sides prove `K_b`, and the board continues without a new approval. Without `boardId`, an existing member who scans the code can't know that it has the key, and would need approval again. On networks without discovery, scanning is the *only* way members find a new host.
- **Scan inside the app only.** A link that opens the app could be claimed by another app, which would then get the secret.
- **Scanning:** parse strictly, try all addresses at once, connect, check `sessionId` and the host's signature, then wait for approval. The joiner types nothing.
- **Remember the address** for reconnecting. On these networks, discovery won't find the host again.
- **Package:** `mobile_scanner` (BSD-3) uses Google ML Kit on Android, which is [not open source](https://developers.google.com/ml-kit/terms). `flutter_zxing` (MIT) avoids that. Its documentation lists camera scanning on Android and iOS only. A full license check comes before adding either one.

### Fallback 3: hotspot

**The hotspot must come from the hosting device.** On iPhones with iOS 18, [reports in Apple's forum](https://developer.apple.com/forums/thread/773086) say that devices on the hotspot no longer receive each other's multicast, and an Apple engineer says they can't reach each other over IPv4. If the host is the hotspot, nobody needs to. This is reported, not tested by us.

**For the v0.3 mesh:** if the reports are right, members on an iPhone's hotspot can't connect to each other directly, so a mesh can't work there. Sending through the host is unaffected. This goes into ADR-006 under Risks.

1. The host taps **Can't connect?** and gets steps for its system: "Turn on your hotspot in Settings, then come back."
2. When a new address appears, the app updates the QR code.
3. The others join that Wi-Fi in their settings and scan the board's QR code.

| Host | Can the app turn it on? |
|---|---|
| Android | Yes, a [local-only hotspot](https://developer.android.com/develop/connectivity/wifi/localonlyhotspot) without internet; needs a permission |
| iPhone, iPad with mobile data | [No API](https://developer.apple.com/forums/thread/773086). Settings only |
| iPad without mobile data | Can't be a hotspot. Someone else hosts |
| Windows, macOS, Linux | Through the system's settings |

v0.1 shows written steps everywhere and turns nothing on itself.

### What the app can and can't tell

**"Discovery is blocked" and "nobody is hosting" look the same.** Both are an empty list. The app must not claim to know which it is.

| What happened | What it means | What the joiner sees |
|---|---|---|
| No private address on any interface | No network | "You're not connected to a network. Join a Wi-Fi network or a hotspot." No internet is needed |
| List still empty after 5 seconds | Nobody hosting, discovery blocked, or permission denied | "No boards found yet. If someone is hosting, scan the QR code on their screen." |
| Address known, connection **times out** (5 s) | Devices are isolated, a firewall blocks it, permission was denied, or the address is old | "Found the board but can't reach it. This network may keep devices apart. Try a hotspot from the host's device." Also mentions the firewall and the permission |
| Address known, connection **refused** | The device is reachable, but the board is not there | "This board is no longer hosted here. Scan the code again." |
| Connected, no valid answer in 10 seconds | Not Nibroom, or broken | "This host isn't responding." |
| Proof failed | Wrong PIN, or not the same board | Existing ADR-002 messages |

These times are for a join that a person started. The background search keeps its 500 ms (ADR-003).

**Permissions.** Both systems ask before an app may use the local network, and a denial looks like a network problem:

- **iOS:** [no API shows or asks for the permission directly](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy). The app can only try, and then mention the setting.
- **Android 17:** apps that target it need [`ACCESS_LOCAL_NETWORK`](https://developer.android.com/privacy-and-security/local-network-permission), for connecting and for accepting connections. Without it, TCP connections typically time out. Hosting, QR, and address joins all need it, so ask when the person taps **Host** or **Join**, and say why.

### "Visible on LAN" indicator

```
 NOT HOSTING --Host--> STARTING --port open, advertised--> VISIBLE
      ^                   |                                 |   |
      |                   +--advertising failed--> HOSTING, NOT LISTED
      |                                              ("use the QR code")
      |                                                     |   |
      +--------- STOPPING (BYE sent, 1 s at most) <--Stop---+   |
      |                                                         |
      +--- PAUSED: no network <--address lost-------------------+
           (returns to VISIBLE with a new address and QR code)
```

- **Stop ends the session.** The host sends BYE, waits up to 1 second for the queues to empty, and closes. Members see "‹host› stopped hosting" and **Host this board** at once, not after 15 seconds.
- BYE speaks only for the connection it arrives on. It is not a "host is dead" message about someone else, which ADR-003 forbids.
- **No "hide but keep hosting" in v0.1.** Members could not find the host again after a short drop.

## B. Transport

### One WebSocket per member

```
 member --+
 member --+-- host ---- linked host (ADR-003) ---- its members
 member --+
```

- **Turn compression off explicitly**, on both sides. It is on by default in Dart. Compressed secrets can leak through their size, and small frames can unpack into large ones.
- **Set `maxPayloadLength` explicitly.** Dart's default is practically unlimited: one 100 MB frame was accepted and filled 100 MB of memory. With a limit, Dart closes the connection with code 1002 and reads none of it (both measured).
- **Refuse upgrade requests that have an `Origin` header.** Otherwise, a web page open on a member's computer could connect to the host.

### Frames

**Before the keys exist:** the JSON text messages from ADR-002, at most 4 KB each. Exactly one message is allowed at each step.

**After that:** binary, each frame encrypted with AES-256-GCM.

```
 encrypted( version: 1 byte | type: 1 byte | payload ) | tag: 16 bytes
```

- Keys, nonces, and the version in CI stay as in ADR-002. `version` in each frame is a consistency check; what stops a downgrade is the CI.
- **The sequence number is never sent.** Both sides count, and the count is the nonce. A replayed, dropped, or reordered frame fails to decrypt.
- **Out of order: close, never queue.** TCP already delivers in order, so a wrong number means tampering or a bug.
- **Max frame: 64 KB** on the wire. Encryption is the reason: `cryptography` in pure Dart handles about 15 MB per second (measured), so 64 KB blocks the app for about 4 ms and 256 KB for about 17 ms, which is a whole screen refresh. A 5,000-point stroke is about 45 KB and fits.
- **Encryption is slow for big boards.** 10.7 MB costs about 0.7 seconds on each side and 53 MB about 3.5 seconds (calculated from the rate). Run bulk encryption in another isolate. `cryptography_flutter` may be faster on phones; measure before adding it.

### Message types

Handshake (text): HELLO, READY, REFUSED, SHARE, CONFIRM, as in ADR-002.

| No. | Type | Direction | Payload | From |
|---|---|---|---|---|
| 1 | JOIN | M→H | Display name, app version, Loro peer id for this opening, and the token it comes from (see [E](#taking-someones-peer-id)) | v0.1 |
| 2 | WELCOME | H→M | `K_b`, title, member number | v0.1 |
| 3 | DENIED | H→M | Reason | v0.1 |
| 4 | BYE | both | Reason: stopped, leaving, kicked, full | v0.1 |
| 5 | HEARTBEAT | both | Empty | v0.1 |
| 6 | MEMBERS | H→M | Member numbers and names | v0.1 |
| 10 | VERSION | both | Version vector: "send me what I'm missing" | v0.1 |
| 11 | SYNC | both | "More follows" flag, then part of a Loro update | v0.1 |
| 12 | UPDATE | both | One live Loro update | v0.1 |
| 13 | STATE_HASH | both | Version vector, hash of the state, and whether this is an answer | v0.1 |
| 20 | EPHEMERAL | both | Member number (set by the host), `EphemeralStore` update | v0.1 |
| 30 | HOSTING | H↔H | `sessionId`, settled | With migration |
| 31 | YIELD | H→H | Empty | With migration |
| 32 | ACCEPT | H→H | Addresses, `sessionId` | With migration |
| 33 | MOVED | H→M | Addresses, `sessionId` | With migration |
| 40 | KEY_ROTATE | H→M | New `K_b` | v0.2 |
| 50–52 | ASSET_REQUEST, ASSET_CHUNK, ASSET_MISSING | both | See [C](#c-images) | v0.2 |

**Differences from the list in the brief:**

- **No SNAPSHOT.** A snapshot is twice the size of the updates (Q5), and a new host starts from its own copy (ADR-003). SYNC covers both. **Snapshots are also refused inside SYNC and UPDATE,** because their list of edits is stored separately from the edits and can be forged (checked in Loro's source).
- **No CURSOR or SELECTION.** They are keys inside EPHEMERAL (ADR-005).
- **No KICK.** It is BYE with the reason "kicked", then KEY_ROTATE to the others.
- **No ASSET_DONE.** The last chunk says it is the last.
- **Added:** MEMBERS, because EPHEMERAL needs sender labels, and BYE.

**Unknown type:** before WELCOME, close. Afterwards, ignore the frame. That lets v0.2 talk to v0.1. It is safe: the sender is a member, and the size and rate limits still apply. A v0.1 app that ignores KEY_ROTATE only has to be approved again.

### Sending

**One queue per connection, and the socket pulls from it.** Feed `WebSocket.addStream` from a generator that picks the next message, encrypts it, and hands it over only when the socket is ready.

- **Order:** heartbeat and control, then UPDATE, then EPHEMERAL, then SYNC, then images. A large sync never holds up a drawing for more than one frame plus what the system has already buffered.
- **A member that never reads can't fill the host's memory.** With plain `add`, 300 MB of frames took 300 MB of memory. With the generator, it stopped after 2 frames (both measured).
- **EPHEMERAL keeps only the newest value per sender and key** while it waits.
- **More than 4 MB of waiting UPDATEs:** drop them, remember that this member is behind, and send the difference by version vector once the queue is empty.

### Syncing

1. After WELCOME, both sides send VERSION.
2. Each answers with the missing updates as SYNC parts of up to 64 KB. The last part has no "more follows" flag.
3. Live UPDATEs may arrive in between. Loro holds back updates whose predecessors are missing.
4. When both sides have applied everything, the member sends STATE_HASH, and the host compares and answers.

- **Reconnecting** is the same, so only the difference is sent. ADR-003's `member` mode comes first.
- **A gap** (Loro reports held-back updates for more than 2 seconds): send VERSION again.
- **Only one sync at a time per connection, and at most one every 5 seconds.** A VERSION costs the sender a few bytes and can cost the host 10 MB.
- **Limit for the assembled parts:** what is left until 200 MB (ADR-007).

### Closing

**A connection to someone who doesn't read can't be closed normally.** Dart refuses to close a WebSocket while the queue is feeding it, so a stuck member would have stayed connected forever. The app therefore keeps the TCP socket itself, waits up to 1 second, and then destroys it.

- **If the socket takes no frame for 30 seconds, disconnect.** The member's heartbeats still arrive, so the silence rule doesn't notice this case.
- **BYE "stopped" goes last,** after the waiting edits. **BYE "kicked" goes first.**

### Keepalive

HEARTBEAT every 5 seconds, both ways. 15 seconds without **any** valid frame means the other side is gone. Check for silence more often than every heartbeat; the first version noticed only after 20 seconds. WebSocket pings aren't encrypted, so an attacker in the middle can answer them for a host that is long gone. Turn `pingInterval` off.

### Limits

| Limit | Value | When exceeded |
|---|---|---|
| Handshake message | 4 KB | Close |
| Frame | 64 KB | Close |
| Time to prove the secret | 10 s | Close |
| Unproven connections | 32 | Close the oldest unproven one |
| Waiting for approval | 5, for 60 s each (ADR-002) | DENIED |
| Frames per connection | 200/s, up to 1,000 at once | Read more slowly |
| Bytes per connection | 2 MB/s, up to 4 MB at once | Read more slowly |
| People on a board | 16 with the host | DENIED "full" |

- **Reading slowly instead of disconnecting.** The host simply waits before reading the next frame, and TCP makes the sender wait. A flooding client then slows only itself: over 12 seconds, the host's memory grew by 3 MB (measured). Disconnecting would punish honest members, whose frames arrive in a burst after every Wi-Fi hiccup.
- **An honest member stays far below:** drawing sends at most 35 KB/s, about 30 to 60 frames per second.
- **The host sets the limit on what it reads from members.** It is per connection. Per person is impossible, since a member can connect twice; the limit of 16 covers that. VERSION, HOSTING, and image requests have their own limits, because they cause work.
- **Connections:** 15 members and 5 waiting for approval, so **20** at the host, which is itself the 16th person. Connections that haven't proven the secret are extra, 32 at most. A linked host is not counted either.
- **Check the limit again on approval.** Two people approved at once for the last place would otherwise both get in.
- **Why 16 (provisional, until phones are tested):** the host sends everyone's drawing to everyone else. If all 16 draw long strokes at once, that is 8 MB/s: about 65 Mbit/s, and half a desktop core for encryption (calculated). 30 people would need 30 MB/s. ADR-003's 30 reconnecting members test shows only that they get in.
- **A hostile host can always waste a member's resources.** The answer is to leave.

## C. Images

**v0.1:** the `asset` field travels inside the board like any other field. There is no message for it. The app shows a placeholder.

**v0.2:** the same encrypted connection. A second connection would need its own keys and limits and gain nothing.

- `ASSET_REQUEST { hash, offset }` asks for the rest from `offset`, so an interrupted download continues.
- `ASSET_CHUNK { hash, offset, last, bytes }`, up to 64 KB per frame, in the lowest place of the queue.
- **When:** as soon as the element appears, not on scrolling. Skip it if the file exists.
- **Who:** members ask the host. If the host doesn't have it, it asks the members one by one, and then its linked host.
- **Two people ask at the same time:** if the host has the file, it serves both. If not, it downloads it once and both wait.
- **Limits:** 10 MB and 40 megapixels per image (Q10); two downloads at a time per member.
- **Check before use:** stop at 10 MB, compare the SHA-256, and only then rename the temporary file. A wrong hash is dropped and asked for from someone else.
- **ASSET_MISSING:** keep the placeholder and ask again when the members change.

## D. Host migration on the wire

The rules are ADR-003's. This is only their transport.

```
 Host X (higher sessionId)                     Host Y
   |  sees Y's advertisement with its own boardId |
   |  or its user scans Y's QR code               |
   |-- handshake in member mode ----------------->|
   |<- HOSTING {sessionId, settled} ------------->|
   |<- VERSION, SYNC, STATE_HASH ---------------->|
   |-- YIELD ------------------------------------>|
   |<------------------- ACCEPT {addresses, sid} -|
   |-- MOVED {addresses, sid} --> X's members     |
   |   X stops advertising, becomes Y's member    |
   |                 X's members --member mode--->|
```

- **X keeps its members until they have moved or 15 seconds have passed**, and passes updates on meanwhile. Then it sends BYE.
- **MOVED is only a hint.** Members prove the new host with `K_b` like any other. If that fails, they search as usual.
- **Heartbeats belong to connections,** so there is nothing to hand over. The new connection has its own.
- **Send HOSTING again** whenever `settled` changes.
- **On networks without discovery,** two hosts never find each other by themselves, and members don't find the new host. Both need a scan of the new host's QR code. The banner says so: "Hosting. Ask the others to scan this code."

## E. Noticing boards that differ

### The problem

Loro identifies an edit by peer id and number. Someone with `K_b` can make two different edits with the same id. Two boards then have the same version vector and different contents, and no sync will ever repair it.

### What the check can and can't see

**Relaying hashes through the host adds nothing.** The host is the only way members reach each other, and members have no keys of their own to sign with.

- With an **honest** host, comparing each member with the host is enough. If A and B differ, at least one of them differs from the host. That takes 1 message per member instead of one per pair.
- A **lying** host can tell A "my hash is the same as yours" and tell B the same. It could do that to relayed hashes, too. Members can't notice.

| Who cheats or fails | Noticed? |
|---|---|
| A bug in Loro, in our code, or in a member's database | **Yes** |
| A member who takes another member's peer id | **Prevented** while the owner is connected, otherwise **yes**, see below |
| A member who gives two linked hosts different edits | **Yes**, when the hosts compare |
| A former host that gave people different edits | **Yes**, as soon as an honest host takes over |
| The current host, sending honest hashes | **Yes**, but no real attacker would |
| **The current host, lying about hashes** | **No** |
| The current host, holding back edits and hiding it | **No.** ADR-003 already accepts this |

So Option 1 doesn't fully solve Q10's finding. It turns a permanent silent difference into one that lasts at most until an honest host takes over.

**What would catch a lying host** is a comparison that doesn't pass through it:

- **In person:** one member shows a QR code with the full hash, and another scans it. A short code to read aloud isn't enough: the host could try variants until two short codes match.
- **Signatures:** each member has a key and signs their edits. But the host also introduces the members, so it could hand out wrong keys. That needs keys checked in person as well.

Both can come later. **Option 2** (host checkpoints) equals the check above in one direction only. **Option 3** (signed log) needs the same member keys.

### The check

- **Hash:** SHA-256 of the board's content as JSON with sorted keys, bytes as base64, and NaN and infinity as marked text. A hostile NaN would otherwise crash the JSON encoder.
- **Not the exported updates.** That would be three times faster and would see the history too, but the same board exports to different bytes: in 166 of 300 random runs, equal boards would have raised a false alarm. The content was equal in all 300 (measured).
- **Leave out empty top-level lists and maps.** Loro shows them only on devices that have read them, which raised a false alarm on an empty board.
- **Compare only when both version vectors are equal.** Otherwise, sync first, unless the missing part is already on its way.
- **When:** after every sync, and after 2 seconds without edits, at most every 30 seconds, and only if the board has changed.
- **Cost:** 0.27 s for 10,000 strokes and 1.4 s for 50,000 (measured). Reading the content out of Loro takes 40 ms and 250 ms of that and blocks the app; the rest can run in another isolate. Never start while someone is drawing.

**Limits**
- **A difference that was overwritten isn't seen,** because the content is equal again. It can come back, for example through undo, and is seen then.
- **A member who edits without a pause prevents the check.** Accepted: the edits are visible.

### When the hashes differ

The order is fixed:

1. **Sync both ways.** If the versions differ, the host was only behind, for example because it opened an older copy. Syncing fixes that, and **nobody sees an alert.**
2. **Compare again with equal versions.** If the hashes still differ, the mismatch is **persistent**. No sync will repair it.
3. **Alert:** "Your board differs from the host's." The host sees the same with the member's name. Nobody can tell which side is wrong.
4. **The user chooses:**
   - **Take the host's copy:** keeps the old copy as a separate board, then syncs from empty.
   - **Save my own copy** (ADR-007): new `boardId`, new key, clean history. Everyone else joins it anew.

**Keep syncing meanwhile.** Stopping would let any member interrupt the board with a wrong hash.

**Two actions that are easy to confuse** (ADR-003 amendment in Turn 4):

| | Host with a new key | Save a copy |
|---|---|---|
| Use it to | Leave a host you don't trust | Repair boards that differ |
| `boardId` | Stays | New |
| `K_b` | New, so the untrusted person is kept out of future traffic | New |
| Boards that differ | **Still differ** | Repaired |
| Others | Approved again | Join a new board, approved again |

### Taking someone's peer id

Found while preparing this draft: a member can send an edit under another member's current peer id. The host accepts it. When the real owner's edit with that number arrives, Loro throws `UsedOpID` on the host, and later on the owner's device too. Later edits get through, so one edit is quietly missing for everyone else (measured).

1. **The peer id comes from a secret.** The device creates a random 16-byte token at each opening. Its peer id is 62 bits of the token's SHA-256. JOIN carries both, and the host checks them. Nobody can claim an id without its token, even while the owner is offline.
2. **One connection per peer id.** A second connection that claims an id without the right token is refused in the handshake. With the right token, it is the same device coming back after a dropped connection, so it **replaces** the old one. Refusing it would lock out an honest member for up to 15 seconds.
3. **No edits in someone else's name.** New edits under the id of the host or another connected member get the sender disconnected. If the owner is still in their first sync, the edits wait, because honest members may bring real ones.
4. **`UsedOpID` isn't a malformed frame.** Don't disconnect the member who triggered it; it is probably the victim. Treat it as a mismatch. The same goes for new edits that arrive under our own id.

**What this doesn't cover**
- **An owner who is offline:** someone can still send edits under that id, because members must be able to pass on each other's old edits. The hash check reports it when the owner returns.
- **A hostile host:** it receives the tokens of its members, and could use one at another host. A token lasts only until the app reopens the board.

**The ids can be trusted before the import.** For updates, Loro computes them from the same decoded edits that it then imports (checked in its source).

## F. Failure modes

| What goes wrong | What happens |
|---|---|
| Connection drops | The member keeps drawing. Try the last address first, then search (ADR-003). After 10 seconds, offer **Host this board** |
| Too many frames | The host reads more slowly. No message, no block |
| Unknown message type | Before WELCOME: close. After: ignore |
| Frame too large, malformed, or not decryptable | Close. The member may reconnect; the third time within a minute, wait 30 seconds |
| Valid frame, bad Loro update | Drop the update, send VERSION. The third time, close |
| Version mismatch | REFUSED "version". The joiner sees which side needs an update. The message isn't authenticated, so a fake can only cause a refusal |
| Advertised board doesn't answer | Timeout, see [A](#what-the-app-can-and-cant-tell) |
| Found by mDNS, but isolated | Same timeout, with the hotspot advice |
| Board is full | DENIED "full" |
| Host's address changes | Connections drop. The host updates its code and advertisement, and members reconnect |
| Phone host is locked | The system may suspend the app. Members notice after 15 seconds. Keep the screen on while hosting |
| Member stops reading | Others don't notice. Dropped after 30 seconds without taking a frame |
| Member is on a slow network | Falls behind, then gets the difference. Others don't notice |
| Fake BYE or MOVED | Impossible without the traffic keys. A hostile host can send them, and members search again |

## G. Spike plan

A Dart command-line program in `spike/q4`, using Q7's handshake, Q3's rules, and Q5's board. Hosts that are frozen, flooded, or measured are their own process. Times are shortened where possible.

| # | Test | Passes when |
|---|---|---|
| 1 | Q7 and Q3 suites | Still pass |
| 2 | Disconnect, both sides edit, reconnect | Equal boards, and fewer bytes sent than for the full board |
| 3 | Host process is suspended, not killed | Host lost after 15 s; connection still open |
| 4 | A proxy answers WebSocket pings for a dead host | Still lost after 15 s |
| 5 | Malformed frames: random bytes, each type cut short, wrong version | Host stays up; the sender's connection closes |
| 6 | 65 KB frame; 100 MB frame; compressed frame | Closed; memory doesn't grow |
| 7 | Replay, drop, and swap frames through a proxy | Closed each time |
| 8 | Flood by one member while another draws | Second member's edits arrive within 200 ms; memory stays flat |
| 9 | Member that never reads | Memory stays flat; others unaffected; it catches up when it reads again |
| 10 | 10 MB sync while someone draws | Drawing arrives within 200 ms |
| 11 | HOSTING, YIELD, ACCEPT, MOVED with members on both sides | One host, all members on it, no edit lost |
| 12a | Member gives two linked hosts different edits | Both hosts report it |
| 12b | Host gives A and B different edits, then an honest member hosts | Reported after the change |
| 12c | **Host gives A and B different edits and lies about the hash** | **Not reported.** Records the known limit |
| 13 | 300 random sessions with undo, reopening, and reconnecting | No false alarm |
| 14 | Peer ids: B connects as Q, then C claims A's id P; C sends edits as A; the same for an offline owner; a forged header | Refused, or reported as a mismatch; the victim stays connected |
| 15 | "Get the host's copy" | Boards equal; old copy kept |
| 16 | `asset` field | Arrives; no image message is sent |
| 17 | QR text: encode, parse, damaged, wrong signing key | Joins, or refused with a reason |
| 18 | Member scans the QR code of a new host | Joins without approval |
| 19 | Address and PIN | Joins |
| 20 | Timeout, refused, and silent host | Three different messages |
| 21 | Stop button | Members know within 1 s; nothing lost |

**Every defense gets a switch that removes it, and its test must then fail:** counter, size limit, slow reading, queue, hash check, peer id rule, heartbeat.

**12c isn't a skipped test or a passing bug.** It checks that this document is still right about the limit.

- **BLOCKER:** 1, 2, 5, 7, 11, 12a, 12b, 13, or 14 fails, or a host crashes.
- **WARNING:** a time target is missed.

**It won't prove:** mDNS, real Wi-Fi, isolation, hotspots, cameras, permissions, or phone speed. Those need two phones, before Phase 1 ends.

## H. Spike results

60 tests in `spike/q4`, all pass. The Q7, Q3, Q5, and Q10 suites pass again after changes to the shared handshake code. **No blocker. Two warnings.** Hosts and members run in one process, except where a host had to be frozen, flooded, or measured; those are separate processes. All connections are on one computer.

| Your list | Result |
|---|---|
| **A. Sync:** full handshake; disconnect, both edit, reconnect without approval | PASS. The first sync sent 107,068 bytes, the reconnect **324** (measured) |
| **B. Transient mismatch:** the host opened an old copy | PASS. Syncing fixes it, no alert |
| **Persistent mismatch** | PASS. The alert appears, and both choices work |
| **Lying host** | **No alert, as documented.** The mismatch is reported once an honest member hosts |
| When it checks: after a sync, after 2 quiet seconds, at most every 30 | PASS |
| 320 random sessions with undo and disconnects | PASS. 2,922 checks, no false alarm, after a fix |
| **C. Malformed:** 14 kinds, and 2,000 random payloads | PASS. The connection closes or the frame is dropped; the host never crashed |
| Oversized: 65,537 bytes and 100 MB | PASS, closed. 100 MB cost the host 1 MB of memory (measured) |
| Replayed, dropped, and swapped frames | PASS, closed each time |
| Flood | PASS, stays connected. The host reads 200 frames/s or 2.1 MB/s; another member's edits still arrive within 77 ms (measured) |
| Unknown type; other protocol version | PASS, ignored; refused in the handshake |
| **D. Heartbeat** with 5 and 15 seconds, host frozen | PASS, host lost after **15.0 s** (measured), also when something answers WebSocket pings |
| HOSTING, YIELD, ACCEPT, MOVED with members on both sides | PASS. One host is left, all 44 edits are there |
| Kick with a new key | PASS. The others come back without approval, the kicked member doesn't |
| Member gives two linked hosts different edits | PASS, both hosts report it |
| **E. Peer ids:** A is P, B is Q, C claims P | PASS, C is refused in the handshake and A stays |
| C sends edits as A, or as the host | PASS, C is disconnected and A keeps its work |
| C sends edits as an **offline** member | Gets in, and is reported when the member returns |
| **F. QR code:** new person, member at a new host, 10 damaged codes, wrong signing key | PASS. The member needs no approval |
| Address and PIN; member mode when the board is known | PASS |
| Host screen order; three different messages for unreachable, gone, and silent | PASS |
| Stop | PASS. Members know after 15 ms (measured), the last edit arrives first |
| **G. `asset` field** | PASS. No image message is sent; the v0.2 types are ignored |
| 16 people and 5 waiting | PASS, after a fix |

**Warnings**

1. **Big edits block everyone's app for a moment.** While the host takes in 40 MB of drawing at once, another member's edit took up to 34 to 570 ms, depending on the run. While a new member receives a board of 10.8 MB, the worst was 23 to 613 ms and the middle 10 ms. The target was 200 ms. Those runs shared one process between all members, so real devices may do better or, on phones, worse. Bulk work belongs in another isolate.
2. **Memory is not flat with large boards.** The host grew by about 300 MB after 40 MB of edits and 470 MB after 80 MB. It grew the same with a member that reads and with one that never does, so the queue isn't the cause. Not examined further.

**Found and fixed in the design**
- An empty board raised a false alarm, a big edit was sent twice, a frozen host was noticed after 20 seconds instead of 15, two people could take the last place, and a member who never reads could not be disconnected.

**Every defense was removed once, and a test failed each time:** counter, size limit, `Origin` check, queue, slow reading, silence, stuck member, peer id owner, peer id token, hash check, checking too early, checking during a sync, empty lists in the hash, and the limit of 16. Two of them needed sharper tests first.

**Not tested:** mDNS, phones, real Wi-Fi, hotspots (including the reported iOS 18 behavior), mesh, cameras, permission dialogs, and compressed frames. ASSET_REQUEST and ASSET_CHUNK exist as numbers only.

## Decisions

Accepted by the maintainer on 2026-12-26:

1. **Lying host:** not noticed in v0.1. Test 12c records the limit.
2. **16 people per board,** provisional until phones are tested.
3. **`boardId` in the QR code.**
4. **Hotspot:** written steps only in v0.1.

**Proposed text for `SECURITY.md`:**

> A dishonest host can show different members different versions of a board. Nibroom compares boards through the host, so a host that also lies about the comparison is not noticed until someone else hosts. Join only hosts you trust. If something looks wrong, compare screens in person.

## Changes for Turn 4

- **ADR-006:** the transport decisions, with the reported iOS 18 hotspot behavior under Risks. **ADR-002:** `boardId` in the QR code, and 10 seconds for the proof instead of 60. **ADR-003:** "Host with a new key" and "Save a copy" side by side.
- **`SECURITY.md`:** the text above.
- **Spec 3.1, 3.5, 3.7:** fallbacks, limits, comparison. **Threat model:** lying host, borrowed peer ids.
- **Skills:** `nibroom-networking`, `nibroom-security` (one connection per peer id, and the two actions), `nibroom-crdt` (the hash, `UsedOpID`), `nibroom-testing`.
