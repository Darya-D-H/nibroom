---
name: nibroom-security
description: Security rules for joining, keys, encryption, and kicking. Apply when touching the handshake, key storage, approval, the PIN or QR code, or any network exposure.
---

# nibroom-security

## When to use
- Changing the join handshake, keys, encryption, approval, or kicking
- Storing, exporting, or logging anything that could contain a key
- Adding a network call or changing discovery
- Importing board updates or files from another device
- Opening, saving, or migrating the database

## Rules

**The sharpest rule: a failed `member` proof never syncs local work.** Otherwise, someone with an old `.nibroom` file could host it and collect newer edits. If the person then joins that board by PIN or QR, open it as a separate copy unless they choose to merge.

**Identity**
- `boardId`: public. Never treat it as proof of anything.
- `K_b` (board key): held by approved members. Store it only in the app's private database, and send it only inside the encrypted channel to an approved member. Never put it in a `.nibroom` file, a log, or an error message.
- `keyId`: public. It only says which `K_b` someone claims to hold.

**Joining**
- CPace only (CPACE-X25519-SHA512). Never derive a key from the PIN directly.
- New members need the host's approval; the PIN alone is not enough. `member` mode doesn't ask again.
- 10 wrong PIN confirmations pause PIN joining until the host makes a new PIN. Check the limit again as each guess arrives, with nothing asynchronous between checking and counting. Otherwise, parallel guesses get past it.
- Show the QR code first. PIN-only joins can be intercepted by an active attacker who can see the PIN. `SECURITY.md` must keep saying so.

**Encryption**
- AES-256-GCM with new keys for every connection, one per direction. The nonce is a counter. A frame that fails to decrypt closes the connection.

**Damaged or hostile updates**
- If importing an update fails or crashes: catch it, close that connection, and keep the local board readable.
- After such an error, reload the last good copy. The open document can be broken even though the error was caught.
- Never save or forward an update that failed to import.
- Some crashes can't be caught, such as a stack overflow. A deeply nested value caused one in the binding and stopped the whole app. Our fork cuts values at 128 levels from `v0.1.2` on, so never use an older version or the pub.dev package.
- The fork is public and carries this security fix. The upstream author was notified by email (ADR-005). Never describe a vulnerability in a public issue.

**Saved data and files (ADR-007)**
- **Refuse a database whose schema version is newer than the app's, and change nothing.** By default, `sqflite` opens it and resets the version. Always pass `onDowngrade`.
- "Save a copy" must survive hostile elements: copy one at a time, skip one that fails, report it, and don't stop.
- Keep at least two verified snapshots on disk, not only "the previous one", which may be damaged.
- At 200 MB, syncing stops and boards drift apart. Show "This board is too large to sync on this device" for as long as the board is open. Never refuse silently.
- A `.nibroom` file can come from anyone. Read only the zip directory first, accept only the known names, and check sizes before unpacking. Import into a separate document, and write to the database last. Don't use `ZipDecoder` directly: it unpacks entries marked as links before you can check them.
- Known gap: if a board contains a hostile element, its JSON export may be refused on import. Use `.nibroom` to move a board.

**Kicking**
- Replace `K_b`, send it to the remaining connected members, and replace the PIN and QR code. Don't use a device-fingerprint blocklist: a modified client can report any fingerprint.
- **Invariant: replacing `K_b` must complete before any new connection is admitted.** Close a connection whose handshake began under the old key, and never send it the new one. Otherwise, a kicked member can slip back in by reconnecting at the right moment.
- If this host is linked to another host, kicking drops the link. The new `K_b` goes only to this host's own members.
- Kicking does not immediately protect members who were offline during the kick. They still trust the old `K_b`, so they trust a board that the kicked person hosts until they meet a host with the new key. Revisit before kicking ships in v0.2.

**Hosting**
- **A settled host never gives way automatically, whatever the other side claims.** Otherwise, any member could take over a live board and kick the real host.
- **Host with a new key** is the way out of a rogue host: it keeps that person out of future traffic. Boards that already differ still differ. **Save a copy** repairs them: a new board from one's own view, with a new `boardId` and `K_b`, which everyone must join again. (Hosting with a new key is designed, not built.)
- Fake advertisements must never receive board data. Test 7 in `spike/q3` checks this.
- Fakes can only delay the search: about 31 seconds at worst per 1,000 silent fakes. For comparison, 30 members reconnecting at once to a real host each took up to 130 ms on a desktop.

**Peer ids (ADR-006)**
- A peer id comes from a secret token, and the host checks both in the handshake. Nobody can claim an id without its token, even while the owner is offline. How it works: `nibroom-networking`.
- Disconnect a sender of new edits under the id of the host or another connected member. If that member hasn't finished the first sync, hold the edits back until then, because honest members may bring real ones.
- **Known gap:** edits under an **offline** member's id get in. The comparison reports it when the real owner returns.
- `UsedOpID` is not a malformed frame. The member who triggers it is probably the victim: report a mismatch, and don't disconnect them.
- The host sees its members' tokens. A hostile host could use one elsewhere while that board is open.

**Comparing boards**
- **A host can lie about the hash,** and nobody notices until someone else hosts. Documented v0.1 limitation. Passing hashes between members wouldn't help, because the host passes them on.
- `SECURITY.md` must keep this text: "A dishonest host can show different members different versions of a board. Nibroom compares boards through the host, so a host that also lies about the comparison is not noticed until someone else hosts. Join only hosts you trust. If something looks wrong, compare screens in person. If you suspect the host, use Save a copy to start a new board from your own view."

**Floods**
- Above 200 frames or 2 MB per second, read that connection more slowly. Disconnecting would punish honest members, whose frames arrive in bursts after a Wi-Fi hiccup.
- During a flood, others' edits took 77 ms at worst (measured). Large updates still miss the 0.2 s target, so a member can slow the board with them. Background work is the planned protection (`nibroom-networking`).

**Network**
- No outbound internet calls in the core product. Discovery is opt-in and passive: no port scans or ARP sweeps.

**Release**
- The custom cryptographic code (about 180 lines) needs an external review before any public release, and a file on GitHub Releases is public. Not yet secured. Until then, give test builds directly to people we know.

## Patterns
### CPace on the `cryptography` package
`X25519().sharedSecretKey(keyPair:, remotePublicKey:)` accepts any 32-byte u-coordinate as the "public key", so it can multiply the password-derived base point. See `spike/q7/lib/cpace.dart`.

What the package doesn't do for us:
- Reject an all-zero shared point. We check it and abort.
- Expose its field arithmetic. Elligator2 uses our own.

## Anti-patterns
- SPAKE2: needs curve point addition, which `cryptography` doesn't expose, and no Dart package was found for all five platforms.
- `BigInt` or branches on secret values in cryptographic code: they leak timing.
- Copying the spike into the app as is: the Q7 spike has no cap on pending approvals. The Q4 spike does, but it is throwaway code too.

## Decisions that affect this
- ADR-002: Board identity and keys. See it for the risks and alternatives.
- ADR-003: Host migration
- ADR-004: CRDT library
- ADR-005: Canvas element model. It has the crash and its disclosure.
- ADR-006: Transport and discovery
- ADR-007: Persistence

## Open questions
- Who does the outside review, and when
- Passphrase or OS keystore protection for `K_b` at rest (v0.2)
- Audit log of joins, leaves, and kicks, stored locally only (v0.3)
