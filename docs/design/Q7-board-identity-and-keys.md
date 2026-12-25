# Q7: Board identity and key establishment

**Status:** Draft. The maintainer accepted the approach on 2026-12-25: CPace, the PIN limitation, and any member can host. The spike passed the same day ([results](#spike-results)). It is final once an ADR records it (Turn 4).
**Assumes:** the attacker has this document, the source, and a copy of all network traffic. See [threat-model.md](../threat-model.md).

## Answers

| Question | Answer |
|---|---|
| What is the board's identity? | A random 128-bit `boardId`, made once when the board is created. It is public and proves nothing. |
| What secret feeds HKDF? | The output of a PAKE (CPace), never the PIN. The PIN, the QR secret, or the board key is only the PAKE's *input*. |
| How does the key survive host migration? | Every approved member already holds the board key, so there is nothing to hand over. |
| Is the key in the `.nibroom` file? | No, and it can't be derived from the file. It stays in the app's local database. |
| How does a client prove it is rejoining the same board? | Both sides run the same PAKE with the board key as input. It proves the host to the client as well as the client to the host. |

Rejected identities: a **content hash** changes with every stroke. An ID **derived from the host's key** breaks when the host changes.

## Values

| Value | Size | Lifetime | Who has it |
|---|---|---|---|
| `boardId` | 128-bit random | Life of the board | Everyone; advertised in mDNS |
| `boardKey` (`K_b`) | 256-bit random | Until a member is kicked | Host and approved members |
| `keyId` | First 8 bytes of `HKDF(K_b, "nibroom/1 key-id")` | Same as `K_b` | Sent in the clear when rejoining |
| `sessionId` | 128-bit random | One hosting run | Everyone; advertised in mDNS |
| PIN | 6 digits | One hosting run, or until replaced | Anyone who can see the host's screen |
| QR secret | 128-bit random | Same as the PIN | Anyone who can see the QR code |
| Host session key | Ed25519 key pair | One hosting run | Private half: host. Public half: in the QR code |
| Traffic keys | 2 × 256-bit | One connection | The two ends of that connection |

**There is no single "real" saved copy.** Every copy with the same `boardId` is an equal replica, and the CRDT merges them. "Save a copy" makes a new `boardId` and a new `K_b`.

## One handshake, three secrets

All three ways in use the same code. Only the input secret and what happens afterwards differ.

| Mode | PAKE input | Wrong guesses | Host approval | Extra check |
|---|---|---|---|---|
| `pin` | 6-digit PIN | Limited to 10 per PIN | Required | None |
| `qr` | 128-bit QR secret | Can't be guessed | Required | Host signature against the key in the QR code |
| `member` | `K_b` | Can't be guessed | Not needed; already approved | None |

**PAKE: CPace, suite CPACE-X25519-SHA512**, from [draft-irtf-cfrg-cpace-21](https://datatracker.ietf.org/doc/draft-irtf-cfrg-cpace/), which is with the RFC Editor.

### Message flow

```
 Joiner                                                   Host
   |  1 HELLO    version, mode, nonceJ, [keyId]             |
   |------------------------------------------------------->|
   |  2 READY    boardId, sessionId, nonceH                 |  or PAUSED / UNKNOWN_KEY
   |<-------------------------------------------------------|
   |      sid = nonceJ || nonceH                            |
   |      CI  = version, mode, boardId, sessionId, keyId    |
   |  3 SHARE    Ya, "joiner"                               |
   |------------------------------------------------------->|
   |  4 SHARE    Yb, "host"                                 |
   |<-------------------------------------------------------|
   |      both compute ISK; abort if the shared point is 0  |
   |  5 CONFIRM  Ta                                         |
   |------------------------------------------------------->|  bad Ta: count it, close
   |  6 CONFIRM  Tb, [signature in qr mode]                 |
   |<-------------------------------------------------------|  joiner checks both
   |================ encrypted from here on ================|
   |  7 JOIN     display name                               |
   |------------------------------------------------------->|  pin/qr: wait for approval
   |  8 WELCOME  K_b, title     (or DENIED)                 |
   |<-------------------------------------------------------|
   |  9 state-vector sync, both ways                        |
   |<======================================================>|
```

- **The joiner confirms first.** The host learns whether the guess was right before it reveals anything, so each guess costs the attacker one counted attempt.
- **Traffic keys:** `PRK = HKDF-Extract(salt = sid, ISK)`, then one expand per direction (`"nibroom/1 j2h"`, `"nibroom/1 h2j"`).
- **Frames:** AES-256-GCM. The nonce is a per-direction counter, and any frame out of order closes the connection. Every connection has new keys, so a nonce is never reused.
- **In `qr` mode:** the joiner checks that `sessionId` matches the QR code, then checks an Ed25519 signature over the sid, CI, and both shares.
- **Nothing about the board's contents is sent before step 8.** The host asks the joiner for nothing before step 7.

### Joiner states

```
             has K_b for this boardId?
 FOUND ---------- yes ---------> PROVING(member) --ok--> SYNCING --> LIVE
   |                                  |                    ^          |
   no                          UNKNOWN_KEY or              |      connection
   |                           proof fails                 |         lost
   v                                  v                    |          |
 ENTER PIN / SCAN QR <------ "Can't confirm this is        |          v
   |                          the same board"              |      SEARCHING
   v                                                       |          |
 PROVING(pin|qr) --ok--> WAITING FOR APPROVAL --WELCOME----+    same boardId
   |                          |                                  advertised
   fails: try again           DENIED: stop                            |
                                                                      v
                                                              PROVING(member)
```

### Host states, per connection

```
 CONNECTED --valid Ta--> PROVEN --member mode-------------------> ADMITTED
     |                     |                                         ^
     | bad Ta              +--pin/qr--> ASK HOST --approve-----------+
     v                                     |
  CLOSED <------------- deny / 60 s -------+

 PIN mode, whole session:  OPEN --10 bad Ta--> PAUSED --host taps "New PIN"--> OPEN
```

Limits: 60 seconds for an unproven connection and 5 people waiting for approval. While PIN joining is paused, QR and member joining still work.

## Reconnect and host migration

1. The connection drops. Clients look for an advertisement with the same `boardId`. The advertisement is only a hint, since anyone can copy it.
2. The client runs the handshake in `member` mode. A fake host doesn't have `K_b`, so it fails at step 6.
3. State-vector sync brings both sides up to date.

A new host does exactly the same thing. It takes its own replica and `K_b`, makes a new `sessionId`, PIN, QR code, and host session key, and starts advertising. Members get back in without being approved again. Q3 still has to decide *who* becomes host; this design makes any member able to.

**Kicking someone** (v0.2): the host closes their connection, makes a new `K_b`, sends it to the members still connected, and replaces the PIN and QR code. Members who were offline must be approved again. This replaces the device-fingerprint blocklist, which a modified client can evade.

## The `.nibroom` file

Contains the format version, `boardId`, title, the **CRDT state**, and assets. It never contains `K_b`.

It must hold CRDT state, not only JSON. If two copies share a `boardId` but one was rebuilt from JSON, merging them duplicates every element. A plain JSON import therefore gets a new `boardId`.

| Opened on | Result |
|---|---|
| A device that has `K_b` | The board can be hosted again, and members rejoin without approval. If a local copy exists, ask: merge, or open as a separate copy |
| Any other device | Contents open. Hosting makes a new `K_b`, so everyone has to be approved |

`K_b` is stored next to the board in the app's private SQLite database, in plaintext, like the board itself (spec Section 3.5). The OS keystore can come with v0.2 encryption.

**Rule: a failed `member` proof never syncs local work.** If someone then joins that board by PIN or QR, it opens as a separate copy unless they choose to merge. Otherwise, anyone with an old `.nibroom` file could host it and collect the members' newer edits.

## Failure modes

| What goes wrong | What happens |
|---|---|
| Attacker records a join and tries every PIN offline | Nothing in the recording confirms a guess |
| Attacker guesses the PIN live | 10 tries per PIN: a 1 in 100,000 chance, and the host must still approve them |
| Attacker burns the 10 tries on purpose | PIN joining pauses; QR and rejoining still work; host taps "New PIN" |
| Fake host copies the name and `boardId` | Members: proof fails, nothing is sent. New PIN joiners: the fake host gets one guess per attempt |
| **Someone who can see the PIN intercepts a PIN joiner** | **Not prevented.** They can sit in the middle, the host approves the joiner's name, and the attacker gets `K_b`. It takes an active attack on the local network. QR joiners are protected by the host's signature. Accepted for the MVP: the host screen shows the QR code first, and `SECURITY.md` states the limit |
| An approved member misbehaves | They can host the board, copy it, or make edits that look like someone else's. Members are trusted until kicked |
| `K_b` leaks from a device | The holder can join until `K_b` is replaced. Recordings of earlier sessions stay unreadable |
| Host dies between steps 5 and 8 | The joiner has no `K_b`, so they join again |
| Host dies after sending a new `K_b` to only some members | Members on different keys can't prove themselves to each other. The stragglers are approved again; no edits are lost |
| Network splits and two members host | Both have the same `boardId` and `K_b`. When they meet again, one joins the other and the CRDT merges. Which one wins is Q3 |
| Both sides replace `K_b` during a split | One key loses; members on that side are approved again |
| Frame replayed, dropped, or altered | Decryption fails, the connection closes, the client reconnects |
| Shared point is zero (invalid key share) | Abort, as CPace requires. The library may not check this, so our code must |
| Old client meets new protocol | The version is part of CI, so a downgrade fails the handshake |

## Why CPace and not SPAKE2

SPAKE2 ([RFC 9382](https://www.rfc-editor.org/rfc/rfc9382)) is sound, but it adds curve points together, and the `cryptography` package has no public API for that. I found no maintained Dart SPAKE2 package for all five platforms. The closest, `spake2plus`, supports only Linux and macOS.

CPace over X25519 needs only X25519 with a custom base point, SHA-512, HMAC, and one mapping function (Elligator2). `cryptography` already has everything except the mapping, so the app gets **no new dependency**. The draft includes test vectors for this exact suite.

**The cost:** we write about 180 lines of cryptographic code ourselves. The draft requires the mapping to run in constant time, so the spike uses fixed-size arithmetic with no branches on secrets instead of `BigInt`. Dart doesn't guarantee constant-time execution, so the code still needs an outside review before release.

## Alternatives considered

- **Compare a code on both screens, no PIN.** Both devices show a 6-digit code, and the host checks that they match before approving. It needs no PAKE and stops the interception case above, because an attacker in the middle produces different codes on each side. Each side must commit to its key before seeing the other's, or the attacker can search for a matching code. It fails silently if the host taps "approve" without looking. This is the fallback if the spike fails, and for PIN joins it is the stronger option when people do compare.
- **QR code only.** The simplest, but a desktop without a camera can't join a board hosted on a tablet.
- **Noise with a pre-shared key.** Good for QR and rejoining, but a 6-digit PIN used as the pre-shared key can be guessed offline. It would need a PAKE next to it, so two handshakes instead of one.
- **A permanent identity key per device.** Would stop members impersonating each other. Not needed to join, rejoin, or kick. Revisit with Q3.

## Smallest spike

A Dart command-line program: no Flutter, no mDNS, no drawing, no storage. Two processes on one computer, talking over a WebSocket, with a text string in place of the board.

| # | Test | Passes when |
|---|---|---|
| 1 | CPace against the draft's X25519 vectors (Appendix B.1) | Every value matches, and all invalid shares are refused |
| 2 | Join with the right PIN, then a wrong one | Right: waits for approval, then gets `K_b`. Wrong: refused |
| 3 | 10 wrong PINs, then the right one | The 11th try is refused until there is a new PIN; `member` mode still works |
| 4 | Stop the host. Start a different process with `K_b` as the new host | The client rejoins with no approval and the text matches |
| 5 | Start a fake host with the same `boardId` and no `K_b` | The client refuses it and sends none of its text |
| 6 | QR join to a host with the right secret but the wrong signing key | The joiner refuses it |
| 7 | Alter one frame, replay another | Both close the connection |

**Stop and use the fallback** if test 1 doesn't pass within two days, or if a fixed-time mapping looks impractical in Dart.

**It won't prove:** speed on phones, behavior on real Wi-Fi, or that the cryptographic code is safe to release.

## Spike results

All seven tests pass on Windows with Dart 3.14.1. The code is in [`spike/q7`](../../spike/q7).

- **CPace:** the generator, key shares, session key (ISK), and all 12 low-order cases match Appendix B.1. The symmetric mode and the optional session ID output aren't used, so they aren't tested. One side's CPace math takes about 2 ms on a desktop.
- **The tests notice missing defenses.** Removing any one of these made a test fail: the zero-share check, the nonce counter, the PIN limit at confirmation, the host's confirmation, the QR signature, or host approval.
- **PIN limit:** the host must check the limit again when the guess arrives (step 5), with nothing asynchronous between checking and counting. Checking only at step 1 lets parallel guesses past the limit.

Not built: the 60-second timeouts and the cap of 5 people waiting. Not measured: phones, real Wi-Fi, and timing leaks.

## Spec changes if this is accepted (for Turn 4)

- Section 3.1: add `boardId` to the mDNS record. Say what the QR code holds: address, `sessionId`, secret, and host public key.
- Section 3.5: name CPace instead of SPAKE2. Replace "rekey on host restart" with "new traffic keys on every connection". Replace the fingerprint blocklist with replacing `K_b`.
- Section 3.6: `.nibroom` holds CRDT state, not only JSON. Add `boardId`, `keyId`, and `K_b` to the database.
