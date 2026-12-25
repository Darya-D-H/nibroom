# Q3: Host migration

**Status:** Draft. The maintainer accepted the approach on 2026-12-25: tap to host, a settled host is never forced off, and the kicking gap is a documented limit. The spike passed the same day ([results](#spike-results)). It is final once ADR-003 records it (Turn 4).
**Assumes:** a public attacker, as in the [threat model](../threat-model.md), and the keys and handshake from [ADR-002](../adr/ADR-002-board-identity-and-keys.md).

## Already answered by Q7

| Original question | Answer |
|---|---|
| Who owns persistence after migration? | The new host. Every other member also keeps their own copy |
| Is state handoff a full transfer or a diff? | There is no handoff. Every member already has the CRDT state, and reconnecting syncs the state-vector difference |
| What if the host dies mid-stroke-commit? | A stroke committed on pointer-up is in the drawing member's own document. A stroke in progress is still on the drawing member's device. Neither depends on the host |

**Two limits on "no data loss":**
- If the *host* is the one drawing when it crashes, its unfinished stroke is gone. Strokes it had finished but not yet sent come back only when that device does.
- Images are not part of the CRDT state. If only the old host had an image's bytes, the image is missing until that device returns. See [Snapshots and images](#snapshots-and-images).

## Answers

| Open question | Answer |
|---|---|
| How is host failure detected? | Each member decides for itself, from its own connection. There is no "host is dead" message, so nobody can send a false one |
| Who becomes host? | Whoever taps **Host this board**. There is no automatic election |
| Two hosts at once? | They connect to each other and sync. A new or empty host gives way; a host that people are using is never forced off |
| How do members find the new host? | They look for the same `boardId` and prove `K_b`, as in any reconnect |
| How do new joiners choose? | They see each host separately, by host name. A PIN works only on the host that shows it, and a QR code names one exact host |
| Is there a member list? | No. `K_b` is the membership. The host only knows who is connected right now |
| Does the new host fetch old snapshots? | No. It starts from its own copy |

## Why a tap instead of an automatic election

1. **The spec requires it.** Section 3.5 says to never advertise unless the user starts a session. An automatic election would put someone's device on the network without asking.
2. **An election needs votes, and votes can be faked.** Members have no permanent identity (ADR-002), so one malicious member could cast many.
3. **Nothing is lost by waiting.** Everyone keeps drawing on their own copy, and it all merges later.
4. **A device may not be able to host.** The firewall may block it, or it may be a phone about to be locked. A person can pick a better one.

The cost is that collaboration pauses until someone taps. If several people tap, the split-brain rules below sort it out.

## Detecting that the host is gone

- The host sends an **encrypted** heartbeat every 5 seconds. WebSocket's own pings are not encrypted, so an attacker in the middle could answer them and hide that the host is gone.
- A member treats the host as lost when the connection closes, or after 15 seconds without any valid frame.
- The member first tries the last address again, and then every advertisement with the same `boardId`. A short network drop therefore leads back to the same host.
- After 10 seconds without a verified host, the app offers **Host this board**. It keeps searching in the background.

## Member states

```
          connection closed, or 15 s of silence
   LIVE ------------------------------------------> SEARCHING
    ^                                              (drawing still works)
    |   verified host found (member mode)              |
    +--------------------------------------------------+
    |                                                  | 10 s without a host
    |   verified host found                            v
    +------------------------------------------- OFFER TO HOST
    |                                             (still searching)
    |                                                  | user taps "Host this board"
    |   verified host found                            v
    +------------------------------------------- LAST LOOK (3 s)
    ^                                                  | nobody found
    |                                                  v
    +------------------ gives way ------------------ HOSTING
```

## Host states

```
                 60 s passed AND at least 1 member connected
      NEW  ------------------------------------------------->  SETTLED
       |   <-------------------------------------------------     |
       |                 last member leaves                       |
       |                                                          |
       | meets a verified host that is                            | meets a verified host
       | settled, or also new with a                              | that is also settled
       | lower sessionId                                          v
       v                                                       LINKED
   GIVING WAY --> member of the other host         (both keep hosting, content syncs,
                                                    each host user may choose to give way)
```

A linked host doesn't count as a connected member. Otherwise, two empty hosts would make each other settled.

## Two hosts with the same `boardId`

A host keeps looking for its own `boardId` while it is hosting.

1. **Link.** When it finds another host, it connects in `member` mode. The host with the higher `sessionId` connects, so there is only one link. A host without `K_b` fails and is ignored. At most 16 attempts run at once, with growing pauses, so fakes can't make a host open hundreds of connections.
2. **Tell.** Inside the encrypted channel, each side sends `HOSTING { sessionId, settled }`.
3. **Sync.** Both exchange state vectors, and the CRDT merges. From now on, each passes on the updates that changed its document. This can't loop, because an update that changes nothing is not passed on.
4. **Decide.**

| This host | Other host | Result |
|---|---|---|
| New | Settled | This host gives way |
| New | New | The higher `sessionId` gives way |
| Settled | New | This host stays |
| Settled | Settled | Both stay, linked. Each host user sees "Ana is also hosting this board" and can choose to give way |

5. **Give way.** The host sends `YIELD` and waits for `ACCEPT`. It then stops advertising, sends its members `MOVED { address, sessionId }`, and closes once they have left or after 10 seconds. If both send `YIELD` at once, the lower `sessionId` accepts and stays.

**What people see:** members who move see a short "Now hosted by Ana" message. No edits are lost, because each member syncs its own copy after moving. If the hosts stay linked, members notice nothing.

**The safety rule: a settled host never gives way automatically, whatever the other side claims.** Without it, any member could advertise the same board, win the tie-break, take over, and kick the real host. A liar can only push aside a host that is new or empty, which is no more than being the first to tap.

**Kicking during a handshake:** if `K_b` changes while someone is still joining, that connection is closed, and they are never sent the new key. Otherwise, a kicked member could slip back in by reconnecting at the right moment.

**Kicking while linked** also drops the link. The new `K_b` goes only to the kicking host's own members; everyone on the other host must be approved again. Otherwise, the other host could pass the new key to the person who was kicked, or a rogue host could make itself impossible to kick.

## Finding the new host

**Existing members**
- Try every advertisement with the matching `boardId` in random order, 16 at a time. Each attempt gets 500 ms in total, not per message, so a fake can't stretch it.
- A host that fails its proof is not tried again (remembered by address and `sessionId`). One that only timed out goes to the back of the queue and gets twice as long next time, up to 4 seconds. Otherwise, a real host that is slow, such as a phone with 30 members reconnecting at once, would never be found.
- **Worst case for the first pass:** fakes × 500 ms ÷ 16. That is about 16 seconds for 500 fakes and 31 seconds for 1,000.
- mDNS records of a dead host can stay cached for up to 75 minutes ([RFC 6762, Section 10](https://www.rfc-editor.org/rfc/rfc6762#section-10)). They cost one failed connection.
- If mDNS is blocked, scan the new host's QR code or type its address. The app still uses `member` mode, so no approval is needed.

**New joiners**
- Never merge or hide entries that share a `boardId`. A fake could hide the real one. Show each with its host name.
- The PIN and QR code belong to one hosting run. When a host gives way, its PIN and QR code stop working, and anyone waiting for approval is told to join the new host.

## No member list

`K_b` is enough to rejoin, and a stored list would prove nothing, because names are chosen by the client. The host keeps only the current connections, for the presence sidebar. People waiting for approval when the host dies must ask again.

## Snapshots and images

- **Snapshots:** the new host starts from its own document. Snapshots are a local way to load faster, so each device makes its own.
- **Version history (v0.3)** would differ between devices. Whether to share it is part of Q10, as is what happens if a device stops while compacting.
- **Images:** after syncing, each side asks for the image hashes it is missing, and anyone connected who has them can answer. Members should download images when they appear, not only when they scroll into view, so that more than one device has each image.

## What a malicious member can do

| Attempt | Result |
|---|---|
| Claim that the host is dead | No such message exists |
| Overload or disconnect the real host | Members try the old address first, then search. If the host really is unreachable, someone hosts. Anyone who can attack the network can do this; it is not prevented |
| Advertise the same board to steal members | Connected members don't switch. A settled host doesn't give way |
| Claim to be settled, or pick a very low `sessionId` | Pushes aside only a new or empty host |
| Host first after a real failure, then stall, hide edits, or let strangers in | **Not prevented.** Any member can host (ADR-002). Members see who is hosting and can choose **Host with a new key** |
| Advertise many fake copies without `K_b` | Each fails its proof. The search takes longer, up to about 31 seconds per 1,000 fakes. Any device on the network can do this, because `boardId` is public |
| Block kicking by hosting at the same time | Kicking drops the link |

**Host with a new key** is the way out of a bad host. A member leaves, makes a new `K_b` for the same `boardId`, and approves people again by PIN or QR. The rogue member still has their old copy of the board, but nothing drawn after that.

**One gap to know about: a kicked member still has the old `K_b`.** Someone who was offline during the kick has it too. If the kicked member hosts the board, that person's app accepts them as genuine and syncs their offline work. The app can't tell, because it never heard about the kick. As soon as that person meets a host with the new key, the app should warn that the board is hosted under two different keys. Closing the gap would need a permanent identity for each board owner, which ADR-002 left out.

## Failure modes

| What goes wrong | What happens |
|---|---|
| Host crashes or leaves | Members notice within 15 seconds and keep drawing. Someone taps to host |
| Host's phone is locked and the system suspends the app | Same as a crash. When it wakes, it is empty, finds the new host, and gives way |
| Nobody taps | Everyone has their own copy. The next person to host collects the edits as the others reconnect |
| Several people tap at once | The last look catches most cases. The rest link up, and the higher `sessionId` gives way |
| Network splits, both halves draw | Each half has a host. When they meet, the edits merge. If both hosts are settled, they stay linked |
| Host gives way, but a member can't reach the new one | That member goes back to searching and keeps its edits |
| New host dies during `MOVED` | Members go back to searching |
| Two hosts can't reach each other, but members can reach both | They stay separate until someone moves. Edits merge when a member moves between them |
| Each half kicked someone, so the keys differ | The hosts can't link. Members of one half join the other by PIN or QR and choose to merge |
| New host has a blocked firewall | Nobody can connect, so it stays empty and gives way to any other host |

## Alternatives considered

- **Automatic election by lowest ID:** seamless, but it advertises without consent and an attacker can pick a low ID.
- **Majority vote (as in Raft):** votes can be faked without identities, and it fails for two-person boards.
- **Host names a successor in advance:** only works when the host leaves on purpose, and the successor may be offline. It could be added later as a suggestion on who should tap.
- **Always letting the newest host win:** makes taking over a live board trivial.

## Smallest spike

A Dart command-line program that reuses the Q7 handshake. No Flutter and no drawing. A list in the test stands in for mDNS, and lines of text stand in for the board. Each member and host is a separate process.

| # | Test | Passes when |
|---|---|---|
| 1 | Kill the host while members are adding lines | Each member notices on its own, nobody hosts without being told to, and after one does, every member has every line |
| 2 | Freeze the host instead of killing it, then wake it | Members notice after the heartbeat limit. Once the new host is settled, the woken host gives way, and its unsent lines appear |
| 3 | Two members host at the same moment, 20 times | One host is left each time, with every member and every line |
| 4 | A member claims to be settled, with the lowest `sessionId`, next to a settled host | The real host stays, and its members don't move |
| 5 | Three settled hosts meet, forming a triangle | All stay, lines reach members on both sides, and the number of messages stops growing |
| 6 | One linked host kicks someone | The link drops, and the other host never receives the new key |
| 7 | 500 fake advertisements, most of which accept the connection and never answer, with the real host tried last | A member finds the real host in under 30 seconds, and no fake receives any text |

Heartbeat and settling times are shortened for the tests.

**Stop and simplify** if tests 3 or 5 don't pass within two days: drop linking, and ask both host users to choose one.

**It won't prove:** mDNS behavior on real networks (Q4), phones suspending the app, image transfer, or merging with a real CRDT.

## Spike results

All seven tests pass on Windows with Dart 3.14.1. The code is in [`spike/q3`](../../spike/q3) and reuses the Q7 handshake.

- **500 fakes:** the real host, tried last, was found in 10.5 seconds. A third of the fakes failed at once with a wrong key, and the rest used up their 500 ms. If all 500 stay silent, the formula gives 16 seconds.
- **Several hosts at once:** in 20 rounds, at least 15 of them real collisions, one host was left each time and no line was lost.
- **500 ms is enough on a desktop:** 30 members reconnecting at once each got in within 130 ms. A phone will be slower, which is why a timeout is retried with a longer limit.
- **The tests notice missing protections.** Removing any one of these made a test fail: the settled-host rule, the loop check, dropping the link on a kick, the silence limit, the `sessionId` tie-break, 16 attempts at once, or the check for a kick during a handshake.

The spike changed the design in two places: the cap on links that a host opens, and the check for a kick during a handshake.

Not built: the 10-second wait before offering to host, the **Host with a new key** action, the warning about two keys, and image transfer. Times were shortened: 0.2 s heartbeat, 0.7 s silence limit, and 1.5 s to settle.

## Spec changes if this is accepted (for Turn 4)

- Section 3.4: replace "session survives host leaving via election + state handoff" with "any member can take over hosting with one tap".
- Section 3.1: add the encrypted heartbeat, and offer **Host this board** in the host-disconnect banner.
