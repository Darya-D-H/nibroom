# Q10: Persistence

**Status:** Draft. The four choices at the end are decided. The spike comes next.
**Builds on:** [ADR-002](../adr/ADR-002-board-identity-and-keys.md) (`boardId`, `K_b`), [ADR-003](../adr/ADR-003-host-migration.md) (every device keeps its own copy), [ADR-004](../adr/ADR-004-crdt.md) (Loro fork `v0.1.2`), [ADR-005](../adr/ADR-005-element-model.md) (hidden deletes, sizes). Becomes ADR-007.

**Labels:** *measured* means tried on one Windows desktop, with throwaway code or in the Q5 spike. *Calculated* means worked out from those numbers. Everything else is design, and the [spike](#k-spike-plan) has to prove it.

## Answers to your three questions

| Question | Answer |
|---|---|
| Cleaning up deleted elements in v0.1? | **Defer to v0.2.** It is only safe once every member has seen the delete, and we can't know that: there is no member list, and a member can be offline for weeks. In v0.1, "Save a copy" makes a clean, smaller board |
| Is the size at 50,000 elements acceptable? | **Yes, but it is 53 MB, not 10.7 MB.** 10.7 MB is 10,000 elements, which is our target. At 50,000 the app warns, and "Save a copy" is the way to shrink |
| Primary key `board_id`? | **Yes.** `session_id` disappears from the database |

### Three premises to correct

| You wrote | Measured |
|---|---|
| 50,000 elements = 10.7 MB | 10,000 = 10.7 MB, 50,000 = 53.4 MB, 100,000 = 106.9 MB |
| Loro 1.21.3 has no history trim | It has one (a "shallow snapshot"), and it works. The problem is [who is offline](#e-trimming-history) |
| Compaction drops old updates, so members can fall behind it | Not here. Compaction only merges rows, and all history stays, so **nobody can fall behind it** |

## Two rules that prevent silent data loss

Both came out of the measurements. In both cases, nothing reports an error.

1. **Never save or reuse Loro's peer id.** Every time a board opens, it gets a new random one, which is Loro's default. Measured: a device lost its last save, reopened with the same peer id, and drew something else. After a full sync, one board had the new element and the other had the lost one. **Both believed they were equal, and further syncing won't fix it.** With a new peer id, both elements arrive everywhere.

   It also protects undo. Measured: with the **same** peer id after a restart, one undo removed the only element on the board, created in the earlier session, although Loro reported zero undo steps.
2. **Never compact past a gap.** If a damaged row is skipped, Loro holds back later edits that depend on it. Those edits are **not** in its exports. Measured: with 1 of 20 rows missing, 5 of 10 elements were held back. A compacted copy didn't contain them, and adding the missing row later didn't bring them back. [How the app finds a gap](#finding-a-gap).

## A. Schema

One SQLite database per app, in its private folder.

```sql
CREATE TABLE boards (
  board_id    BLOB PRIMARY KEY CHECK (length(board_id) = 16),
  title       TEXT NOT NULL,      -- copy of meta.title, for the board list
  board_key   BLOB NOT NULL,      -- K_b
  key_id      BLOB NOT NULL,
  opened_at   INTEGER NOT NULL,   -- for the board list only
  opening     INTEGER NOT NULL DEFAULT 0,
  last_seq    INTEGER NOT NULL DEFAULT 0  -- the newest update saved
);

CREATE TABLE updates (
  board_id  BLOB NOT NULL REFERENCES boards ON DELETE CASCADE,
  seq       INTEGER NOT NULL,     -- 1, 2, 3, ... per board, no gaps
  part      INTEGER NOT NULL,
  ops       TEXT NOT NULL,        -- which Loro edits are inside
  data      BLOB NOT NULL,
  PRIMARY KEY (board_id, seq, part)
);

CREATE TABLE snapshots (
  board_id  BLOB NOT NULL REFERENCES boards ON DELETE CASCADE,
  number    INTEGER NOT NULL,     -- 1, 2, 3, ...
  part      INTEGER NOT NULL,
  upto      INTEGER NOT NULL,     -- contains every update up to this seq
  data      BLOB NOT NULL,
  PRIMARY KEY (board_id, number, part)
);
```

`PRAGMA foreign_keys` must be switched on for every connection; SQLite ignores the rules otherwise. `PRAGMA user_version` holds the version of the schema.

- **No row is larger than 512 KB.** Bigger data is split over several rows, written in one transaction. The makers of `sqflite` report a read limit of [about 1 MB per row](https://github.com/tekartik/sqflite/blob/master/sqflite/doc/handling_errors.md) on Android and iOS. A 10 MB snapshot would be written without an error and then couldn't be read.
- **`seq` counts per board and is never used twice.** `last_seq` changes in the same transaction as the row. A counter based on the remaining rows could go back after compaction. A new edit would then get a number below `upto`, and be ignored on the next start.
- **No `sessions` table.** A session is one hosting run (ADR-002), and nothing reads old ones. The v0.3 audit log can add its own table.
- **No index for "which updates has a peer seen?"** Loro answers that from the open board. For a member missing 100 strokes, it takes 1 ms at 50,000 elements (measured). Tracking it per peer in SQL would repeat this work, and could be wrong.
- **No `assets` table in v0.1.** Images come in v0.2, and adding a table then is easy. See [G](#g-images-v02).

| Rows for a board of 50,000 strokes (calculated) | Rows | Size |
|---|---|---|
| Never compacted: two rows per new element | 100,000 | 65 MB |
| With this design: recent updates, at most | about 20,000 | 13 MB |
| With this design: two snapshots | 204 | 107 MB |

Deleting a board deletes its rows. SQLite may leave the old bytes in the file until it needs the space.

## B. Snapshots

**A snapshot is the complete board with its history, in Loro's own format.** Not a difference from the previous one: a chain of differences breaks when one link is damaged.

**Store Loro's "all updates" export, not its "snapshot" export.** Despite the name, the first is the better snapshot for us:

| 10,000 strokes (measured) | Size | Load |
|---|---|---|
| Every edit as its own row | 13.0 MB | 329 ms |
| Loro's "snapshot" export | 21.5 MB | 130 ms |
| **Loro's "all updates" export** | **10.7 MB** | **143 ms** |

At 50,000 elements, the "snapshot" export also loads slightly faster (726 against 876 ms, Q5 spike), but takes twice the space.

- **Not JSON.** It loses the history, and members could no longer merge (ADR-002).
- **Images** are only references: the snapshot holds their hashes, never their bytes.
- **Every device makes its own** (ADR-003). Snapshots are never sent as such.

### What is saved, and when

| Event | Action |
|---|---|
| My own edit (one Loro commit) | Goes to the writer at once |
| An edit from someone else | Import it, read the changed elements, **then** save it. If it crashes the app, it was never saved |
| An import with missing parts (`pending`) | Not saved and not forwarded. Sync again by version vector |

One background writer takes everything that is waiting and stores it in one transaction, in order. Reads and writes never block drawing.

**Settings:** `journal_mode=WAL`, `synchronous=FULL`. With `NORMAL`, a power cut can [undo the last transactions](https://www.sqlite.org/pragma.html). `FULL` costs 0.6 ms per save instead of 0.03 ms (measured, desktop SSD), which nobody will notice on a background thread.

**A full disk** must never pass silently. Show "Not saved", keep the board in memory, and try again.

## C. Compaction

Compacting writes a new snapshot and deletes the rows it replaces.

**One trigger: the updates since the last snapshot exceed 1 MB or a quarter of the snapshot, whichever is larger.** Then compact at the next pause of 5 seconds without local input. If there is no pause, do it at twice that size, when the pen lifts.

- A fixed number of updates doesn't work. After 1,000 small moves it would rewrite 53 MB of a big board to tidy up 0.1 MB.
- With a quarter, the app writes about 5 bytes per byte of edits at most (calculated).
- **Not when closing:** phones may stop an app at any moment. Recent updates load quickly anyway. 50,000 elements load in 0.82 s, both as one snapshot and as a snapshot plus a quarter of updates (measured). Import the parts one after the other: Loro's `importBatch` took 1.52 s.
- **No "Compact" button.** It wouldn't make the board visibly smaller. "Save a copy" does.

**One transaction does it all:**

1. Insert the new snapshot. `upto` is the last update before the first gap.
2. Delete all snapshots except the new one and the one before it.
3. Delete the updates that the **older** remaining snapshot contains.

The updates since the older snapshot stay, so that one can also rebuild the complete board.

| Measured | 10,000 elements | 50,000 elements |
|---|---|---|
| Export, on the drawing thread | 51 ms | 146 ms |
| Write, in the background | 238 ms | 707 ms |
| Database after several snapshots, with SQLite's own log | 43 MB | 214 MB |

The export happens during a pause, but 146 ms can be felt if someone starts drawing at that moment. The spike should measure phones as soon as there is a Flutter build.

### Finding a gap

Loro alone can't tell: it doesn't know what was in a row that is damaged or missing. So we keep our own account:

- **`seq`** shows that a row is missing: the numbers since the last snapshot must run without a hole up to `boards.last_seq`.
- **`ops`** says which edits a row holds, as Loro reported them when it was saved: peer id, first, and last number. It is stored apart from `data`, so it survives when `data` is damaged.

**A row is covered** when the open board's version includes all its `ops`. Compaction goes up to the last row before the first one that is missing or not covered. If that is no further than the last snapshot, it doesn't run.

This one check covers every case, because it asks the question that matters: is everything I'm about to delete really in the snapshot?

| Case | What happens |
|---|---|
| Damaged row | Not covered. Compaction stops before it. A sync brings the edits, the row counts as covered, and compaction continues |
| Later rows that depend on it | Loro holds them back, so they aren't covered either. The same sync releases them |
| Missing row | A hole. Nobody knows what was in it. After a **complete sync with a member**, and if all later rows are covered, the app fills the hole with an empty row and continues |
| Edits that no member has | Stay uncovered, and compaction stays stopped. The rows are kept, in case a member who is offline has them. The board works and can be copied; it just grows |

*Complete sync* means: both sides exchanged version vectors, and neither lacks anything the other has.

**Rejected:**
- **A "sync complete" marker from the host, alone.** The host can't have an edit that never left this device. It would allow compaction exactly when our own edits are held back. We use it only to close a hole.
- **Confirmation from every member.** There is no member list, and one lost phone would block it forever.

**A member who was away for months** sends their version vector and gets the difference, as always. The history is complete on every device.

## D. Cleaning up deleted elements

**Deferred to v0.2.** Two steps are needed, and the first is useless alone:

| 10,000 strokes, half of them deleted (measured) | Full history | Trimmed history |
|---|---|---|
| Hidden, as in ADR-005 | 10.7 MB | 11.3 MB |
| Really removed from the document | 10.9 MB | **5.8 MB** |

So "removed at the app layer" doesn't help: **the content stays in Loro's history until that is trimmed too.** Deleted text can also still be read in the file (measured).

**How would we know that everyone has seen a delete?**

| Idea | Why it fails |
|---|---|
| A list of members | There is none. `K_b` is membership (ADR-002) |
| Members confirm | One lost phone blocks cleaning forever |
| Changing `K_b` | Changes who may join, not what they have seen. Someone offline during a kick still has edits |
| Remove after 30 days | An edit made offline before that would be refused |

**v0.1 has one way to clean up: "Save a copy".** ADR-002 already gives a copy a new `boardId` and a new `K_b`. We only decide that it contains what is visible, and no history.

## E. Trimming history

Loro can trim. What happens then (measured):

| Member | Result |
|---|---|
| Has seen the trim point | Syncs normally, both ways |
| Older, without own edits | Gets everything |
| Older, with an offline edit | Receives the host's changes, but **the host refuses their edit** |
| The host then reloads its board from that member's complete copy | Everything is there, but the trimmed history is back |

The last row could become a safe v0.2 design, because no edit is lost. It needs a new protocol step, and one old member undoes the trimming. **Don't trim in v0.1.**

### "Save a copy" as the workaround

| | |
|---|---|
| Result | Half-deleted board: 10.7 MB becomes 5.1 MB, in 0.7 s (measured). One note moved 100,000 times: 1 MB becomes 0.5 KB trimmed (measured) |
| Everyone must join again | New `boardId`, new `K_b`, so new approvals |
| Edits of members who are offline | Stay in the old board, and don't reach the new one |
| Undo and hidden elements | Gone in the copy |
| The old board | Stays until someone deletes it. Nothing is lost by copying |

## F. Limits

**Limit the bytes, not only the elements.** One note moved 100,000 times is a single element with 1 MB of history. The app always knows the size: the last snapshot plus the updates since.

| | Warn | Stop |
|---|---|---|
| Board, with history | 50 MB (about 47,000 strokes) | 100 MB (about 94,000 strokes): no new elements **on this device** |
| One stroke | | 5,000 points; continue in a new one (ADR-005) |
| Text in one element | | 10,000 characters |
| Image (v0.2) | | 10 MB and 40 megapixels |

- **At the warning:** a visible message, "This board is getting large", with a **Save a copy** button. "Save a copy" is also in the board menu, not hidden in settings.
- **At the stop:** moving, deleting, and exporting still work. **Edits from others are still accepted and saved.** Refusing them would split the board, because two people can pass the limit together while offline.
- **At 200 MB, stop syncing, and never silently.** From then on, this board differs from the others. The app shows, for as long as the board is open: **"This board is too large to sync on this device"**, with **Save a copy**. Without this limit, a hostile member could fill every disk. What is saved stays, and can be exported.
- **Why 100 MB:** 100,000 elements take 3.2 s to load and 1.2 GB of memory (measured, Q5). A phone will probably not manage that. **We haven't measured phones, so these limits are provisional. Revisit them after testing phones.**

## G. Images (v0.2)

Decided now, built with images. The v0.1 app only shows a placeholder.

- **Files, not database rows:** `assets/<sha256>` in the app's private folder. The Android limit alone rules out large rows.
- **Same bytes, one file.** Two boards can share it, so boards and images are many-to-many. A small table `board_assets (board_id, hash)` records which board uses what.
- **Order:** write to a temporary file, flush, rename, **then** commit the element. An element never points to bytes this device lost.
- **On receiving:** ask for missing hashes at once, not when they scroll into view (ADR-003). Check the hash before saving; check size and pixels before decoding.
- **Cleaning up:** delete an image only when the last board that uses it is deleted from this device. A hidden element counts as a use, because undo can bring it back. After a crash, delete files that no board uses.
- **"Save a copy"** takes only the images it shows.

## H. Import and export

**`.nibroom` is a zip:**

```
manifest.json      format: 1, boardId, title
board.loro         the "all updates" export
assets/<sha256>    from v0.2
```

- `K_b` is never in it. Deleted content and the history are. The export dialog must say so, and offer "Save a copy" as the clean alternative.
- `format` is the version of the file layout. `meta.schema` inside the board is the version of the content (ADR-005). They change separately.
- **Writing:** temporary file in the same folder, flush, rename. A crash never leaves half a file under the real name.
- Reading a zip needs a package: `archive` (MIT, [checked](../adr/ADR-001-stack.md#dependency-licenses)).

**A `.nibroom` file can come from anyone.** Checks, in this order; the first failure stops with a clear message:

1. File at most 500 MB. Unpacked, `board.loro` at most 200 MB and `manifest.json` at most 64 KB, **counted while unpacking**, because sizes written in a zip can lie.
2. Only the names above. Names in the zip are never used as paths.
3. `format` is known. If it is newer: "Please update Nibroom".
4. Import into a separate, empty document, then read every element once with the checks from ADR-005.
5. If this device already has the `boardId`, ask: merge, or open as a separate copy.
6. Only now write to the database.

Damaged file: refuse it completely and change nothing. There is no partial import.

| Case | Behavior |
|---|---|
| v0.1 file, v0.2 app | Opens. Missing fields use defaults |
| v0.2 file, v0.1 app | Opens if `format` is still 1. Unknown elements are kept (ADR-005), but v0.1 ignores the image files, so exporting again from v0.1 leaves them out |
| JSON | Always a new `boardId` and `K_b`. At most 200 MB and 100,000 elements. Every value is checked like an update from a stranger |
| Database newer than the app | Refuse to start, and change nothing |
| Database older than the app | Copy the file with `VACUUM INTO`, then migrate in one transaction |

## I. Recovery

**No separate backup files.** Two snapshots in the database cover a damaged snapshot. SQLite transactions cover a crash while writing: everything in a transaction is there afterwards, or nothing is. That also answers "snapshot first or delete first": both happen together.

Loro detects damage by itself. Of 4,000 exports with one flipped bit, it refused 3,999, and the last one loaded correctly. All 600 that were cut short were refused (measured). That covers accidents. An attacker can recompute the checksum (Q1), but can't write to this database.

**Opening a board:**

1. Set `opening = 1` and commit.
2. Load the newest snapshot. If Loro refuses it, start again with an empty document and the previous one.
3. Import the updates after that snapshot's `upto`, one by one. **Skip a damaged one, keep its row, and continue.**
4. After the first drawing, set `opening = 0`.

| Problem | Result |
|---|---|
| Newest snapshot damaged | The previous one plus its updates gives the complete board |
| One update damaged | The board opens, and says that something is missing. Later edits that depend on it are held back. **Rule 2 applies: compaction stops there.** The next sync with a member who has the edits fills the gap |
| A damaged own edit that nobody else has | Lost, with the later edits that depend on it. The message must say so |
| Both snapshots damaged | `K_b` is still there, so the next sync brings the whole board |
| `opening` is still 1 at the start | The last attempt probably crashed, and some crashes can't be caught (ADR-005). Don't open the board automatically. Offer the previous snapshot without later updates, as a separate copy |
| The database can't be opened | Rename it, start a new one, and say so. Other members still have the boards, but `K_b` is lost, so joining needs approval again |

**A new update that fails to import** is never saved or forwarded, and its connection is closed (ADR-004). Skipping is only for rows we saved ourselves.

### Undo after a restart

**Undo doesn't survive closing the app, with or without a new peer id.** Loro keeps the undo steps only in memory. Measured: after reopening with a new peer id, there are zero steps, and undo does nothing. New edits can be undone as usual.

So the new peer id takes nothing away. It makes undo safe, because the old id lets one undo remove a whole session (rule 1). Losing the connection is different: the board stays open, the peer id stays, and undo still works (Q5).

**Documented limitation for v0.1.** Undo that survives a restart would need our own saved list of steps.

**Only one running app may use the database.** The app holds an exclusive lock. A second one shows "Nibroom is already open".

### A risk for ADR-006

Rule 1 also describes an attack. A hostile member can send two people different edits under the same peer id and number. Their boards then differ, and syncing doesn't notice. Only the accident is measured; the attack follows from it. **Proposal for the transport ADR:** when two members have the same version, compare a hash of the visible board, and warn if it differs.

## J. Encryption at rest (v0.2)

- **A separate layer.** Data is encrypted on its way to the disk. Sync has its own encryption (AES-GCM per connection) and doesn't change.
- **The passphrase has nothing to do with `K_b`.** `K_b` is shared by all members, changes after a kick, and is itself one of the secrets to protect.
- **Two steps:** a random data key encrypts everything. A key derived from the passphrase, with a slow function such as Argon2id, encrypts only the data key. Changing the passphrase then rewrites one small value.
- **Encrypted with AES-256-GCM:** each `data` value, `title`, `board_key`, and each image file. Each value is bound to its board, table, and row, so that nobody can swap them. Ids, sizes, and times stay readable.
- **The tables don't change.** v0.2 adds one table with the salt and the encrypted data key.
- **`.nibroom` files get their own passphrase,** because the receiver doesn't know yours.
- A forgotten passphrase can't be recovered. The app must say so first.
- **Alternative:** encrypt the whole database, for example with [SQLite3MultipleCiphers](https://pub.dev/documentation/sqlite3/3.3.1/topics/hook-topic.html). That also hides ids and sizes, but needs a different SQLite package than `sqflite`. Compare both in v0.2.

## K. Spike plan

A Dart command-line test in `spike/q10`, with the board from `spike/q5`. It uses `sqflite_common_ffi`, which runs without Flutter. Its license and that of `archive` are fine ([ADR-001](../adr/ADR-001-stack.md#dependency-licenses)).

| # | Test | Passes when |
|---|---|---|
| 1 | Save and reload 100 elements | Same board, including hidden elements |
| 2 | 1,000 elements, compact, reload. Also 200 random sessions with compaction at random moments | Same board every time |
| 3 | A member with a version from before three compactions, and with offline edits | Both boards equal |
| 4 | Deleted elements pile up | Size recorded. "Save a copy" holds only visible content, and the deleted text isn't in the file |
| 5 | Damaged snapshot: one bit, cut short, or a missing part | The previous one gives the complete board |
| 6 | Damaged update, and a missing `seq`: compact, sync, compact again | Compaction holds before the gap, loses nothing, and continues after the sync |
| 7 | **Kill the process** 200 times at random moments while it saves and compacts | Every edit reported as saved is there. The database is never damaged |
| 8 | Lose the last save, reopen, draw, sync. Undo after reopening | Both boards equal (rule 1). Undo leaves earlier sessions alone |
| 9 | `.nibroom`: round trip, merge, separate copy. Then delete another board, edit, and reload | Same board, no duplicates, no `K_b` in the file, and the last edit is there |
| 10 | Hostile `.nibroom`: zip bomb, false sizes, `../` names, damaged data, newer format, nested values | Refused with a reason, database unchanged |
| 11 | JSON round trip | New `boardId`, same visible board |
| 12 | A crash that can't be caught while opening | The next start offers the previous version |
| 13 | A full disk | An error is shown, nothing saved earlier is lost |
| 14 | Times and sizes at 10,000 and 50,000 | Load under 1 second |
| 15 | Limits: warn, stop adding, stop syncing, with small numbers | Each one is reported, none is silent |
| 16 | The `asset` field | Two elements with one hash keep one reference each; no bytes are sent |

**Mutation checks:** reuse the peer id (8 must fail), compact past a gap (6 must fail), count `seq` from the remaining rows (9 must fail), delete old rows in a separate transaction before writing the snapshot (7 must fail).

**Blockers:** lost data, unnoticed damage, a failed sync after compaction, a failed recovery.
**Warnings:** a missed speed target, documented edge cases.

**It won't prove:** phones, a real power cut (killing a process doesn't lose what the system has already accepted), or a damaged disk.

## Decided on 2026-12-26

1. **Clean up deleted elements in v0.2, not v0.1.** Until then, "Save a copy" is the only way to shrink a board.
2. **"Save a copy" contains only what is visible:** no history and no deleted content. It is one feature for privacy and size. The cost: everyone joins the copy again.
3. **Limits: warn at 50 MB, stop adding at 100 MB, stop syncing at 200 MB.** Provisional until we measure phones.
4. **No image test in the spike.** It checks only the `asset` field.

## If accepted, Turn 4 changes

- **Spec:** 2.4 (persistence), 3.6 (tables, limits, no trimming), 3.7 ("avoid unbounded update logs": compaction merges rows, but history grows).
- **Skills:** `nibroom-crdt` (both rules, saving, compaction), `nibroom-security` (importing files), `nibroom-testing`, `verify`.
- **ADR-006:** the hash check against boards that differ unnoticed.
- **Q5 design:** "copy its visible content into a new board" becomes "Save a copy".
