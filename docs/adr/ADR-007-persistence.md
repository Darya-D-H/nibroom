# ADR-007: Persistence

**Status:** Accepted. The Q10 spike passed: 65 of 65 tests.
**Date:** 2026-12-26. Amended the same day: [memory and the size limits](#amendment-memory-and-the-size-limits).

## Context
Every member keeps a full copy of the board (ADR-003), and nobody can fetch lost work from a server. So a device must not lose saved edits when the app crashes, the power fails, or part of the file is damaged. Boards also only grow, because deleting hides an element (ADR-005).

The full design and measurements are in the [Q10 design](../design/Q10-persistence.md). The code is in [`spike/q10`](../../spike/q10).

## Decision

**One SQLite database per app. Each board has a numbered list of updates and at least two verified snapshots.**

**Schema.** `board_id` is the key. A session is only one hosting run (ADR-003).

| Table | Holds |
|---|---|
| `boards` | One row per board: title, board key, the number of the newest update, and how often opening failed |
| `updates` | Edits since the older snapshot. Each row has its number and the Loro edits it holds |
| `snapshots` | Complete boards with their history, in Loro's "all updates" format |
| `assets` | Which board uses which image. Created with images in v0.2 |

There is no `sessions` table, because nothing reads it. No row is larger than 512 KB, because Android can't read rows above about 1 MB.

**Saving**
- **A fresh Loro peer id every time a board opens.** Never save or reuse one. After a lost save, a reused id makes two boards differ while both believe they are in sync. After a restart, it lets a single undo remove the whole earlier session.
- Updates are numbered per board, by us and not by Loro.
- An update from someone else is imported and read first, and saved only then.

**Compaction**
- It merges updates into a new snapshot, up to the first one that is missing, or whose edits the open board doesn't have. It continues after a sync has brought those edits.
- Waiting is safe: no incomplete snapshot is written, and no row is deleted.
- All history stays, so a member who was away for months can still sync.

**Snapshots**
- Each device makes its own. A new host starts from its own copy (ADR-003).
- Keep the newest two **verified** ones. Verified means that the board was loaded from it, or that it was read back and passed Loro's checksum before the old one was deleted.
- When loading, use the newest one that works, then the updates after it.

**Recovery**

| Problem | Behavior |
|---|---|
| Damaged snapshot | Use the older verified one. The result is complete |
| Damaged saved update | Skip it, log it, keep the row, and tell the user. A sync brings the edits back |
| Damaged update from a member | Don't save or forward it, and close the connection |
| Crash while writing | In the database, one transaction: all of it or nothing. For exported files, a temporary file and a rename |
| Crash while opening | Offer an earlier version as a separate copy |
| Database from a newer app | Refuse to open it, and change nothing |

**Undo** doesn't survive closing the app. Loro keeps it only in memory.

**Shrinking**
- Cleaning up deleted elements waits for v0.2. It is safe only when all members have seen the delete. We can't know that, because the board key is the only sign of membership (ADR-002).
- **"Save a copy" is the only way to shrink a board.** The copy has a new `boardId` and a new `K_b`, and only what is visible: no history, no deleted elements. It copies one element at a time. One that fails is skipped and reported, and doesn't stop the copy.

**Size limits (provisional).** They count bytes with history, not elements.

| Size | The app |
|---|---|
| 50 MB | Warns, with a **Save a copy** button |
| 100 MB | Adds no new elements on this device. Edits from others are still accepted |
| 200 MB | Stops syncing and says so: "This board is too large to sync on this device" |

### Amendment: memory and the size limits

The limits above were set against file size, **not memory**. The Q4 spike showed that memory is several times larger, so a phone may run out before a limit is reached.

| Board | Memory | |
|---|---|---|
| 50,000 strokes, 53 MB | **333 MB** after opening, **633 MB** after reading every element | Measured in Q5, whole program |
| 40 MB of edits made on the host | About **300 MB** more than before, in runs from 150 to 370 MB | Measured in Q4 |
| 50 MB | About 375 MB | Calculated: 7.5 times, from the Q4 row. The Q5 row shows that it can be more |
| 100 MB | About 750 MB | Calculated the same way. In Q5, a board of 107 MB took 666 MB after opening and 1,245 MB after reading (measured) |

**The limits stay for now. Revisit them after testing phones.** The 100 MB and 200 MB limits may need to come down, and the warning at 50 MB may come too late on a phone. All figures are from one Windows desktop.

**Images (v0.2):** files named by SHA-256, stored once per device. A device downloads an image as soon as its element appears, not on scrolling (ADR-003).

**Import and export:** `.nibroom` keeps the `boardId` and holds the Loro state and images, never the board key. A JSON import gets a new `boardId` (ADR-002).

## Results

Measured on one Windows desktop.

| Test | Result |
|---|---|
| Compaction with a missing or damaged update | PASS: waits, and continues after a sync |
| Lost save, then new edits, with a fresh peer id | PASS: both boards equal |
| Undo after a restart | Undoes nothing. Known limitation |
| App killed 200 times while saving and compacting | PASS: no saved edit lost |
| Newest snapshot damaged, cut short, or gone | PASS: complete board from the older one |
| 200 random sessions on two devices, with lost saves | PASS: boards equal |
| Hostile `.nibroom` and JSON files, two zip bombs | PASS: all refused |
| "Save a copy" of 10,000 elements, half deleted | 10.7 MB becomes 5.3 MB |
| Load 10,000 elements | 0.15 to 0.28 s |
| Load 50,000 elements | WARNING: 1.0 to 1.9 s |

**The 50,000 time depends on the state of the computer.** The hardware was the same in every run. The first runs took 1.3 to 1.9 s; the last one, later that night, took 1.0 s. The Q5 program first took 0.9 s, and 1.3 s when repeated during the slow period. What slowed the computer is not known.

Six rules were broken on purpose, one at a time. Tests failed each time.

**Three problems found and fixed in the spike:**
1. `sqflite` silently opens a database from a newer app and resets its version number.
2. One hostile element could stop "Save a copy".
3. After skipping a damaged snapshot, compaction kept the damaged one and would have deleted the good one.

## Consequences

**Positive**
- A crash, a damaged row, or a damaged snapshot doesn't lose what other rows hold.
- Nobody can fall behind compaction.
- Moving to another host changes nothing in the database.

**Negative**
- Boards only grow until v0.2. 50,000 elements take 53 MB, and about three times that in the database.
- "Save a copy" does not shrink the board in place. Everyone must join the copy again, and edits of members who are offline stay in the old board.
- The rules on peer ids and gaps are ours to keep. Loro doesn't enforce them.

**Risks**
- **50,000 elements are at or over the 1 second target,** depending on what else the computer is doing. The target is provisional too.
- **At 200 MB, boards drift apart,** because edits no longer sync. The message must stay visible while the board is open. Never refuse silently.
- **The limits come from a Windows desktop.** Revisit them after testing phones.
- **A hostile member can still make boards differ silently,** by sending two people different edits under the same peer id and number. This follows from the peer id test; the attack itself is not tested. [ADR-006](ADR-006-transport.md) now compares a hash of the board when versions are equal.
- **`sqflite` resets the version of newer databases.** The app must always pass `onDowngrade` and refuse.
- **JSON export:** if a board contains a hostile element, its JSON may be refused on import. Use `.nibroom` to move a board.
- **No member has the edits of a damaged row:** those edits are lost. Compaction then waits forever, and the board grows until someone saves a copy.
- **Prebuilt SQLite:** a dependency downloads it during the build. See [ADR-001](ADR-001-stack.md).
- **Not tested:** any system other than Windows, `sqflite` on phones, a real power cut, a damaged disk, and the real limits of 100 and 200 MB. The limits were tested with small numbers.

## Alternatives considered
- **`session_id` as the key:** a board has many sessions, so its history would be split. Rejected.
- **Cleaning up deleted elements in v0.1:** we can't know that everyone has seen a delete. Rejected.
- **Trimming Loro's history:** a trimmed host refuses the edits of members who were offline. Rejected.
- **Reusing the peer id:** boards differ silently, and undo can remove a whole session. Rejected.
- **Falling back only to the previous snapshot:** that one may be damaged. Rejected.
- **Trusting a "sync complete" marker from the host:** the host can't know about edits that never left this device. Rejected.
