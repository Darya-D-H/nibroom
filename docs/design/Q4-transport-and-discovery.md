# Q4: Transport and discovery

**Status:** Draft. The transport decisions will be recorded as ADR-006 (planned).
**Assumes:** the attacker has this document, the source, and access to the network, and may be an approved member or the host. See [threat-model.md](../threat-model.md).

"Measured" means run on one Windows desktop for this draft. "Calculated" and "guess" are marked. Nothing was tried on phones or real Wi-Fi.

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

- **`boardId` is new compared to ADR-002.** Without it, an existing member who scans the code can't know that it has the key, and would need approval again. On networks without discovery, scanning is the *only* way members find a new host.
- **Scan inside the app only.** A link that opens the app could be claimed by another app, which would then get the secret.
- **Scanning:** parse strictly, try all addresses at once, connect, check `sessionId` and the host's signature, then wait for approval. The joiner types nothing.
- **Remember the address** for reconnecting. On these networks, discovery won't find the host again.
- **Package:** `mobile_scanner` (BSD-3) uses Google ML Kit on Android, which is [not open source](https://developers.google.com/ml-kit/terms). `flutter_zxing` (MIT) avoids that. Its documentation lists camera scanning on Android and iOS only. A full license check comes before adding either one.

### Fallback 3: hotspot

**The hotspot must come from the hosting device.** On iPhones with iOS 18, [reports in Apple's forum](https://developer.apple.com/forums/thread/773086) say that devices on the hotspot no longer receive each other's multicast, and an Apple engineer says they can't reach each other over IPv4. If the host is the hotspot, nobody needs to.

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
| 1 | JOIN | M→H | Display name, app version, Loro peer id for this opening | v0.1 |
| 2 | WELCOME | H→M | `K_b`, title, member number | v0.1 |
| 3 | DENIED | H→M | Reason | v0.1 |
| 4 | BYE | both | Reason: stopped, leaving, kicked, full | v0.1 |
| 5 | HEARTBEAT | both | Empty | v0.1 |
| 6 | MEMBERS | H→M | Member numbers and names | v0.1 |
| 10 | VERSION | both | Version vector: "send me what I'm missing" | v0.1 |
| 11 | SYNC | both | "More follows" flag, then part of a Loro update | v0.1 |
| 12 | UPDATE | both | One live Loro update | v0.1 |
| 13 | STATE_HASH | both | Hash of the version vector, hash of the state | v0.1 |
| 20 | EPHEMERAL | both | Member number (set by the host), `EphemeralStore` update | v0.1 |
| 30 | HOSTING | H↔H | `sessionId`, settled | With migration |
| 31 | YIELD | H→H | Empty | With migration |
| 32 | ACCEPT | H→H | Addresses, `sessionId` | With migration |
| 33 | MOVED | H→M | Addresses, `sessionId` | With migration |
| 40 | KEY_ROTATE | H→M | New `K_b` | v0.2 |
| 50–52 | ASSET_REQUEST, ASSET_CHUNK, ASSET_MISSING | both | See [C](#c-images) | v0.2 |

**Differences from the list in the brief:**

- **No SNAPSHOT.** A snapshot is twice the size of the updates (Q5), and a new host starts from its own copy (ADR-003). SYNC covers both.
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
4. When both sides have applied everything, each sends STATE_HASH.

- **Reconnecting** is the same, so only the difference is sent. ADR-003's `member` mode comes first.
- **A gap** (Loro reports held-back updates for more than 2 seconds): send VERSION again.
- **Only one sync at a time per connection, and at most one every 5 seconds.** A VERSION costs the sender a few bytes and can cost the host 10 MB.
- **Limit for the assembled parts:** what is left until 200 MB (ADR-007).

### Keepalive

HEARTBEAT every 5 seconds, both ways. 15 seconds without **any** valid frame means the other side is gone. WebSocket pings aren't encrypted, so an attacker in the middle can answer them for a host that is long gone. Turn `pingInterval` off.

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
| People on a board | 16 with the host | BYE "full" |

- **Reading slowly instead of disconnecting.** The host simply waits before reading the next frame, and TCP makes the sender wait. A flooding client then slows only itself: over 12 seconds, the host's memory grew by 3 MB (measured). Disconnecting would punish honest members, whose frames arrive in a burst after every Wi-Fi hiccup.
- **An honest member stays far below:** drawing sends at most 35 KB/s, about 30 to 60 frames per second.
- **The limit is per connection.** Per person is impossible, since a member can connect twice; the limit of 16 covers that. VERSION, HOSTING, and image requests have their own limits, because they cause work.
- **Why 16:** the host sends everyone's drawing to everyone else. If all 16 draw long strokes at once, that is 8 MB/s: about 65 Mbit/s, and half a desktop core for encryption (calculated). 30 people would need 30 MB/s. ADR-003's 30 reconnecting members test shows only that they get in.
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
| A member who takes another member's peer id | **Yes**, see below |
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
- **Compare only when both version vectors are equal.** Otherwise, ignore the message; the next one will come.
- **When:** after every sync, and after 2 seconds without edits, at most every 30 seconds, and only if the board has changed.
- **Cost:** 0.27 s for 10,000 strokes and 1.4 s for 50,000 (measured). Reading the content out of Loro takes 40 ms and 250 ms of that and blocks the app; the rest can run in another isolate. Never start while someone is drawing.

**Limits**
- **A difference that was overwritten isn't seen,** because the content is equal again. It can come back, for example through undo, and is seen then.
- **A member who edits without a pause prevents the check.** Accepted: the edits are visible.

### When the hashes differ

One mismatch is certain, so there is no second try. Nobody can tell which side is wrong.

- **Keep syncing.** Stopping would let any member interrupt the board with a wrong hash.
- **The member sees:** "Your copy of this board is different from the host's." The host sees the same with the member's name.
- **Get the host's copy:** keeps the old copy as a separate board, then syncs from empty.
- **Save a copy** (ADR-007): new `boardId`, new key, clean history.

**"Host with a new key" doesn't repair this.** It keeps out a member nobody trusts, but the conflicting edits stay in the board. If the host is the suspect, use **Save a copy** and host that. It does both, and everyone is approved again.

### Taking someone's peer id

Found while preparing this draft: a member can send an edit under another member's current peer id. The host accepts it. When the real owner's edit with that number arrives, Loro throws `UsedOpID` on the host, and later on the owner's device too. Later edits get through, so one edit is quietly missing for everyone else (measured).

1. **The host knows each member's peer id** from JOIN. It drops an update that contains new edits under an id that belongs to another connected member, and closes the sender's connection.
2. **An id already in use is refused at JOIN.** The app then takes a new one.
3. **`UsedOpID` isn't a malformed frame.** Don't disconnect the member who triggered it; it is probably the victim. Treat it as a mismatch.

The rule doesn't cover an owner who is disconnected at that moment. The hash check does. Open: whether the ids can be trusted from Loro's metadata before the import; the spike must test a forged header.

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
| Board is full | BYE "full" |
| Host's address changes | Connections drop. The host updates its code and advertisement, and members reconnect |
| Phone host is locked | The system may suspend the app. Members notice after 15 seconds. Keep the screen on while hosting |
| Member is on a slow network | Falls behind, then gets the difference. Others don't notice |
| Fake BYE or MOVED | Impossible without the traffic keys. A hostile host can send them, and members search again |

## G. Spike plan

A Dart command-line program in `spike/q4`, using Q7's handshake, Q3's rules, Q5's board, and Q10's store. Each device is its own process. Times are shortened where possible.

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
| 14 | Member uses another's peer id, also with a forged header | Refused, or reported as a mismatch; the victim stays connected |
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

## Design questions

1. **Lying host:** is it acceptable that v0.1 doesn't notice a host that lies about hashes? Recommended: yes, say so in `SECURITY.md`, and consider the in-person comparison for v0.2. If so, the blocker "divergence not detected" applies to tests 12a and 12b, not 12c.
2. **16 people per board,** including the host: is that enough? Recommended: yes, until phones are measured.
3. **`boardId` in the QR code:** a small addition to ADR-002. Recommended: yes, because members on networks without discovery would otherwise need approval again.
4. **Android's built-in hotspot:** written steps only in v0.1? Recommended: yes. It adds a permission and native code for one platform.

## Changes for Turn 4

- **ADR-006:** the transport decisions. **ADR-002:** `boardId` in the QR code, and 10 seconds for the proof instead of 60.
- **Spec 3.1, 3.5, 3.7:** fallbacks, limits, comparison. **Threat model:** lying host, borrowed peer ids.
- **Skills:** `nibroom-networking`, `nibroom-security`, `nibroom-crdt` (the hash, `UsedOpID`), `nibroom-testing`.
