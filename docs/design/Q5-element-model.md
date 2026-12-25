# Q5: Canvas element model

**Status:** Draft. The [spike](#l-spike-results) ran on 2026-12-25 and found two blockers, both still open. The three choices at the end are decided. Not accepted yet.
**Assumes:** Loro 1.21.3 ([ADR-004](../adr/ADR-004-crdt.md)), and a [public attacker](../threat-model.md): anyone who holds the board key can send any update.

**Labels:** *measured* means tried on Loro 1.21.3 on one Windows desktop, in `spike/q5` or with earlier throwaway code. *Calculated* means worked out from those numbers. Everything else is design.

## Answers

| Question | Answer |
|---|---|
| Where do elements live? | `elements`: a `LoroMap` from id to one `LoroMap` per element |
| Where is the z-order? | `order`: a `LoroMovableList` of ids, back to front (your Option 2) |
| How is an element deleted? | By setting `deleted: true`. Its map and its place in `order` are never removed |
| One person deletes, another edits | The element stays deleted, and the edit is kept inside it. Undoing the delete brings back both |
| What is an element's id? | 128 random bits, as the map key |
| How are stroke points stored? | As packed bytes, written once, never changed |
| What happens with an unknown type or field? | It is kept, never rewritten, and shown as a grey box |

## A. Structure

```
meta      LoroMap           schema, title
elements  LoroMap           id -> LoroMap (one per element)
order     LoroMovableList   ids, back to front
```

| Option | Verdict |
|---|---|
| 1. Map only, z-order as a number in each element | Two elements can get the same number. Fractional positions with the id as a tie-break would fix that, but we would have to write and test that code |
| **2. Map plus a list of ids** | **Recommended.** Loro merges reorders itself. The usual objection, keeping two containers in step, mostly disappears, because nothing is ever removed from either |
| 3. One list of element maps | Every edit must first find the element's position, and positions change while others reorder |

Selection, undo, and presence always refer to an element by **id**, never by position.

### Reading a board

`elements` and `order` can still disagree after a hostile or partial update. Every device applies the same rules, so all of them draw the same board:

1. Walk through `order`. Skip anything that isn't the id of a valid element. If an id appears twice, the first one counts.
2. Valid elements missing from `order` go on top, sorted by id.
3. Skip elements where `deleted` is `true`.

Readers never repair the document. If several devices repaired it at once, they would add the same id several times.

## B. Identity

- **Value:** 128 random bits from a secure generator, like `boardId`, written as 32 lowercase hex characters. No package is needed.
- **Place:** it is the key in `elements`, and is not repeated inside the element.
- **Collisions:** for one million elements, the chance of any collision is about 1.5 × 10⁻²⁷ (calculated).
- **Copies:** paste and duplicate always make new ids.
- **Not a secret.** A member can write to any id. The id gives no protection.

Ids made from Loro's own container ids don't work: undoing a removal creates a new container with a new id.

## C. Schema

**Every element**

| Field | Value | Changes? |
|---|---|---|
| `type` | String | Never |
| `pos` | `[x, y]` | Yes |
| `size` | `[w, h]` | Yes |
| `rot` | Radians, around the center. Missing means 0 | Yes |
| `deleted` | Boolean. Missing means `false` | Yes |

`pos` and `size` are each written as one value. Two people moving the same element can't end up with one person's x and the other's y.

**By type**

| Type | Fields | Changes? |
|---|---|---|
| `stroke` | `points`, `pressure`, `tilt` | Never |
| | `color`, `width` | Yes |
| `rect`, `ellipse`, `diamond`, `triangle` | `color`, `width`, `fill` (missing means none) | Yes |
| `line`, `arrow` | `color`, `width`. The end point is `pos + size`, so `size` can be negative | Yes |
| `sticky` | `text` (`LoroText`), `color` | Yes |
| `text` | `text` (`LoroText`), `color`, `fontSize`, `align` | Yes |
| `image` (v0.2) | `asset` (SHA-256 as hex), `pixels` `[w, h]` | Never |

Only `text` is a nested container. Everything else is a plain value. Colors are integers, `0xAARRGGBB`.

**Stroke data**
- `points`: x and y as 32-bit floats, little-endian, relative to `pos`.
- `pressure` and `tilt`: one byte per point, 0 to 255. Left out when the pen or mouse doesn't report them.
- Pressure is stored **after** the author's pressure curve. Everyone then sees the same stroke, without needing the author's settings.
- Predicted points are never stored.
- Resizing a stroke changes `size`. The app scales the points when it draws them.

| 10,000 strokes of 100 points with pressure | List of numbers | Packed bytes |
|---|---|---|
| All updates | 28.4 MB | **10.4 MB** |
| Saved snapshot | 57.8 MB | **21.2 MB** |
| Reading every element | 310 ms | **84 ms** |

(Measured.) The JSON export unpacks the bytes into numbers, so it stays readable without Nibroom.

**Left out on purpose: `author`, `createdAt`, `updatedAt`.** No feature in the spec uses them on an element. There is also no trustworthy author: members have no permanent identity (ADR-002), and a modified client can write any name. If v0.2 adds `author`, store the display name as an optional field, labeled as unverified. Elements made before then show "unknown author" (measured). A name survives host migration; a session ID means nothing afterwards. Use the wall clock only for display, never to decide which edit wins. The cost of waiting: elements made before then will have no author.

## D. Z-order

Order is freeform. Any element can be above any other.

| Action | Operation |
|---|---|
| Add | Append the id, so new elements go on top |
| Bring to front, send to back | `move` to the end or the start |
| Bring forward, send backward | `move` past the next *visible* element |
| Delete | Nothing. The id keeps its place, so undo restores it there |

What Loro does (measured):

| At the same time | Result |
|---|---|
| Two people move the same element | One move wins, the same on both devices. The element appears once |
| One reorders, another adds or removes other entries | Both changes are kept |
| A moves an element, B moves it later, A presses undo | B's move stays |

Finding an id means reading the list, which takes 1 ms for 10,000 elements and 14 ms for 50,000 (measured). No extra index is needed.

## E. Edits at the same time

| Situation | Result | |
|---|---|---|
| Different fields of one element | Both kept | Measured |
| The same field, such as color | One wins, the same everywhere. Acceptable: the loser sees it and can change it again | Measured |
| Two moves of one element | One whole position wins | Follows from the row above |
| Move against resize | Both kept, unless the resize also moves the corner; then one `pos` wins | Measured for the simple case |
| Stroke points against stroke color | Can't conflict. Points never change | Design |
| Delete against edit | Stays deleted, and the edit is kept | Measured |
| Delete while someone has it selected | The selection drops ids that are no longer visible | Measured |
| Delete while someone types in it | The editor closes and says who deleted it. The typed text is kept in the element | Design |
| Reorder against delete | Independent: one changes `order`, the other changes the element | Measured |

"Wins" is decided by Loro's logical clock, then by peer id. It isn't always the edit made last by the clock on the wall.

### Why delete is a flag

This is the main choice in this document. All rows are measured:

| | Remove the element | Set `deleted: true` |
|---|---|---|
| A deletes; B types " world" at the same time | Element gone | Element hidden, "hello world" kept |
| A then presses undo | "hello" comes back. **B's text is lost for good** | "hello world" comes back |
| 5,000 of 10,000 strokes deleted: snapshot | 21.1 MB | 21.2 MB |

Removing elements would break your own blocker rule: no delete and edit race may lose data. The flag costs almost nothing, because Loro keeps the history of removed elements anyway. It would matter only if we trimmed history: 11.0 MB against 5.7 MB.

**Edit-wins was rejected.** A note you deleted would reappear because someone else was still typing in it.

**Two limits**
- **Both delete the same element:** neither person's undo brings it back (measured). Nothing is lost, and a "recently deleted" list in v0.2 could restore it.
- **Privacy:** deleted text and strokes stay in the board and in `.nibroom` files. That is also true if elements are removed, because Loro keeps the history. The app must say so. Removing deleted content, and a clean export without it, belong to Q10. Until then, deleted content stays in the file.

## F. Text

- `text` is a `LoroText` inside the element's map. This works, and typing by two people merges letter by letter (measured).
- Undo removes only your own letters, also when someone typed next to them (measured).
- **Open blocker:** if two people erase the same letters at the same time and both press undo, the letters come back twice. "hello" becomes "hehello" (measured). Loro's undo types erased letters again as new ones. Nothing is lost.
- The element's creator adds the `LoroText` once. Nobody replaces it later: if two people did, one version of the text would disappear.
- Send each edit as it is typed, not when the field loses focus. Otherwise people can't type together live. Losing focus only ends the undo step.
- Positions are UTF-16, as in Flutter.
- Text typed through an input method (such as Japanese) while others edit the same note depends on Flutter, and is a Phase 2 test.

## G. Images

The `image` type and its `asset` field are in the v0.1 schema. Drawing images comes in **v0.2**, as in the spec.

- The element holds the SHA-256 hash and the pixel size. The bytes are stored outside Loro, in the `assets` table and folder.
- After syncing, a device asks for the hashes it is missing, and downloads them when they appear, not when they scroll into view ([Q3](Q3-host-migration.md#snapshots-and-images)).
- Check the hash of every received file before saving it. Check its size and pixel count before decoding it, because a small file can unpack into a huge image.
- Until the bytes arrive, draw a placeholder of the right size.
- **Never delete an image just because its element was deleted.** Undo, or a member who was offline, may need it again. Cleaning up is part of Q10.
- JSON export holds only the hash. `.nibroom` includes the bytes.

## H. Changes to the schema

- **`meta.schema`** is the lowest schema version that can safely *edit* the board. It starts at 1. An app that only knows a lower version opens the board read-only and asks the user to update.
- **New types and new optional fields don't raise it.** Only a change that an old app would damage does.
- **A field never changes its meaning.** A new meaning gets a new name.
- **No version in each element.** `type` and the fields that are present say enough.
- **`.nibroom`** has its own version for the file layout, as already decided in Q7.

| Case | Behavior |
|---|---|
| Old app, unknown type | Kept. Drawn as a grey box when `pos` and `size` are valid. Can be moved, reordered, and deleted |
| Old app, unknown field | Kept and ignored |
| New app, old board | Missing fields use their defaults. Opening a board never rewrites it |

This works only if **apps write single fields, and never write a whole element back**.

`meta.schema` can be misused: a hostile member can raise it and make the board read-only for everyone. They could also delete everything, so this adds no new power. "Save a copy" still works.

### Don't trust what arrives

Check every value when reading it. Values of the wrong type arrive intact and don't disturb Loro (measured).

| Problem | Result |
|---|---|
| An element that isn't a map, or has no `type` | Skipped |
| `pos` or `size` missing, not two numbers, not finite, or beyond ±10,000,000 | Skipped |
| Wrong type in an optional field | Default used |
| `points` not a multiple of 8 bytes, or with a value that isn't finite | Skipped |
| `pressure` or `tilt` of the wrong length | Ignored |
| More than 5,000 points, or 10,000 characters | Only the first part is drawn |
| `text` isn't a `LoroText` | Drawn empty, can't be edited |

Skipped elements stay in the document. JSON export must also handle values that aren't finite, because JSON can't store them.

## I. Undo

- **"Your own edits"** means the edits made in this running app. Losing the connection doesn't matter, because the document stays open. After the app restarts, there is nothing to undo (measured).
- **One undo step is one commit.** A commit can change several fields and elements, so moving 20 selected elements is one step.
- **Set `mergeInterval` to zero.** Otherwise, Loro joins quick separate actions into one step.
- **Typing** is grouped until a pause or until the field loses focus. If someone else's edit arrives in between, the group splits into two steps (measured). Acceptable.

| Undo of | Result |
|---|---|
| Move, color, reorder | The old value returns, unless someone changed it since. Then theirs stays (measured) |
| A step that someone has fully overwritten | Skipped. The step before it is undone instead (measured). This can surprise: if you add a note, color it, and someone recolors it, your undo hides the note |
| Delete | The element returns in its old place, with everyone's edits |
| Create | The element is hidden; see below |

### Creating an element takes two commits

Undoing a creation normally removes the element, and that loses other people's edits again. Measured: A adds a note, B types in it, A undoes and redoes at the same time. B's text is gone.

1. **First commit, not recorded for undo:** add the complete element with `deleted: true`, and add its id to `order`. The commit has the origin `new`, which the undo manager is set to ignore.
2. **Second commit, recorded:** set `deleted: false`.

Undo then only hides the element, and redo shows it again with B's text (measured). If only the first commit arrives, nobody sees anything.

**Rule: after creation, no code path removes an element or an entry in `order`.**

**Loro commits are not database transactions.** A commit groups changes into one update and one undo step, but can't be rolled back. Check all values before the first write.

## J. Ephemeral state

| In `EphemeralStore` | In the document |
|---|---|
| Name and color of a member, cursor, selection | |
| Stroke being drawn | The stroke, on pointer-up |
| Drag, resize, or rotation in progress | `pos`, `size`, `rot`, on release |
| Shape being drawn | The shape, on release |
| Which note someone is editing | The text, as it is typed |

**What is committed together:** a stroke with all its points; a shape with its style; a drag with every element in it; an empty note, before typing starts. A cancelled action commits nothing.

**Handing over without a flicker:** the draft carries the id of the future element. Others hide the draft as soon as that id is visible in the document. The author removes the draft after committing.

### Four rules that Loro makes necessary

1. **Set the timeout to one year, and remove members ourselves.** `EphemeralStore` compares the sender's clock with ours. With the default of 30 seconds, a device whose clock is 31 seconds behind is **invisible to everyone**. The spike measured this with a clock one minute behind. Devices without internet often have wrong clocks. The host already knows who is connected, through the heartbeat. When a member leaves, drop their state.
2. **Keep one store per member and connection.** The host labels each message with its sender, and a member can only write to their own store. In a shared store, a hostile member could overwrite someone's cursor with a date far in the future and freeze it.
3. **Send a long stroke in pieces.** Points go into chunks of 128, each under its own key, and only the last chunk is sent again.

4. **Leave 2 ms between two writes to the same key, timed with a stopwatch.** Loro silently drops a second write in the same millisecond. That could leave a finished draft on other screens. Comparing Dart's clock is not enough: on Windows it ran up to a few milliseconds apart from Loro's, and a test failed now and then because of it.

| Sending 30 times per second | Per person drawing |
|---|---|
| Whole stroke, 2,400 points (10 seconds at 240 Hz) | 650 KB/s |
| Last chunk only, 128 points | 35 KB/s at most |

(Calculated from measured message sizes.) Someone who joins or reconnects gets everything once. Rule 2 needs a sender label in the protocol; that goes into the transport ADR (ADR-006 after the renumbering below).

## K. Sizes

Measured in the spike with a compiled program. Smooth random strokes of 100 points, with pressure. Times are the middle of three runs:

| | 10,000 | 10,000, half deleted | 50,000 | 100,000 |
|---|---|---|---|---|
| All updates | 10.7 MB | 10.7 MB | 53.4 MB | 106.9 MB |
| Snapshot | 21.5 MB | 21.5 MB | 107.5 MB | 215.0 MB |
| Without history (not used) | 11.3 MB | 11.3 MB | 56.3 MB | 112.7 MB |
| Export all updates | 51 ms | 55 ms | 146 ms | 506 ms |
| New member applies all updates | 273 ms | 285 ms | 876 ms | **3,192 ms** |
| Load snapshot | 176 ms | 215 ms | 726 ms | 2,675 ms |
| Read and check every element | 216 ms | 184 ms | 918 ms | 2,768 ms |
| Export JSON | 1.4 s | 0.8 s | 4.9 s | 13.1 s |
| Changes for a member missing 100 strokes | 107 KB, under 1 ms | 107 KB, 1 ms | 107 KB, 1 ms | 107 KB, 2 ms |
| Applying those changes | 2 ms | 2 ms | 2 ms | 4 ms |
| Memory after opening | 71 MB | 72 MB | 333 MB | 666 MB |
| Memory after reading every element | 163 MB | 112 MB | 633 MB | **1,245 MB** |

- **50,000 elements stay under the 1 second target, barely. 100,000 don't.** Q10 has no size limit yet; these numbers are its input.
- Applying is slower than in the draft (75 ms and 447 ms). The spike opens a real board with its undo manager, and its program holds more in memory. We didn't separate the causes.
- **Never read the whole board for each change.** Reading 10,000 elements takes 216 ms. The app must update only what changed.
- **Export JSON in the background,** in another isolate.
- **History only grows, also after deleting** (measured). One note moved 1,000 times takes 6.2 KB of updates; without history it would be 0.5 KB. Q10 has to solve this.
- **Sending is the slow part, not merging.** 46.4 MB takes about 7 seconds at 50 Mbit/s (calculated). Show progress when someone joins a big board, and simplify strokes before committing them.
- **Send updates to a new member, not a snapshot.** They are half the size.
- **Design target:** 10,000 elements. Warn at 50,000, the largest board that still opens in under a second. No hard limit, because two people working offline could pass it together.
- **Stroke limit:** 5,000 points, about 45 KB. At the limit, commit the stroke and continue in a new one.
- **Not measured:** phones and drawing speed.

**Trimming history (for Q10).** Loro can make a "shallow" snapshot without old history. Don't use it in v0.1. Measured: a host loaded one, and a member who had been offline came back. Loro **refused that member's edits**. Any member can be offline for weeks (ADR-003), so this would lose work. For now, boards only grow. Until Q10 finds a safe way, the only way to shrink one is to copy its visible content into a new board with a new `boardId`.

## L. Spike results

Dart command-line tests in `spike/q5`: 62 tests, all green in three full runs in a row. **Green does not mean no blockers.** The doubled text is written down in a test as the current behavior, and the crash is not in the public tests at all.

### Open blockers

1. **A crafted update can close the whole app,** and again each time the board is opened. Anyone with the board key can send one. The cause is known, and a small fix works in a private copy. The details stay private until a fixed version is published.
2. **Text can be doubled** when two people erase the same letters at the same time and both undo (see F).

### Results

All results are measured.

| Test | Result |
|---|---|
| **A. Edits at the same time** | |
| Different fields; stroke points against color; move against resize | PASS, both kept |
| Same field; two moves of one element | PASS, one whole value wins |
| Delete against edit | PASS, stays deleted and the edit is kept inside |
| Reorder against delete | PASS, order kept without the deleted element |
| **B. Random sessions,** three people, 80 steps each, a fourth joins late with shuffled and repeated updates | |
| 200 sessions with every kind of edit | PASS, boards equal, no element or letter lost or doubled |
| 200 sessions with 3,156 undos and redos | PASS for equal boards and no lost data. One letter doubled, by blocker 2 |
| **C. Undo** | |
| One edit; several elements in one step; after reconnecting; after remote edits | PASS |
| Undo and redo of a creation while someone types in it | PASS, their text is kept |
| Undo of a delete | PASS, old place and all edits return |
| **D. Order** | |
| Reorder against reorder, delete, and add; same element; different types | PASS, no id twice |
| `order` holds ids only (option 2) | PASS |
| **E. Text** | |
| Two people type in one note, with emoji | PASS, nothing lost or doubled |
| Undo one letter; text is in the document, not ephemeral | PASS |
| Both erase the same letters, both undo | **FAIL, blocker 2** |
| **F. Schema** | |
| Unknown type, unknown field, missing `author` | PASS |
| **G. Ephemeral state** | |
| Draft stroke in chunks, then committed | PASS, exactly one copy at every step |
| Cursor and selection arrive and are not saved | PASS |
| Clock 1 minute behind, 1 minute ahead, 30 days behind | PASS after rule 4 in J was corrected |
| A member can't overwrite another's state | PASS |
| **H. Size** | |
| 10,000 and 50,000 elements | PASS, under 1 second |
| 100,000 elements | WARNING, 3.2 seconds and 1.2 GB |
| Half of the elements deleted | PASS, same size: 10.7 MB |
| History only grows | Confirmed, left to Q10 |
| **I. Both delete the same element** | WARNING as expected: neither undo restores it, nothing else breaks |
| **Hostile values:** wrong types, missing fields, numbers that aren't finite, broken `order` | PASS, everything else is still drawn |
| **One crafted update** | **FAIL, blocker 1** |
| **JSON export and rebuild** | PASS |
| **Two processes over the Q7 connection** | PASS |

**The tests notice broken rules.** Removing elements instead of hiding them fails 6 tests. Creating in one commit fails 4.

**Not tested:** `pressure` and `tilt` of the wrong length (the spike doesn't read them), `meta.schema`, damaged updates (Q1 covers them), the canvas, pen input, phones, real Wi-Fi, image transfer.

## Decided on 2026-12-25

1. **Delete is a flag, and delete wins over edits.** Undo can bring the element back. Cleaning up deleted content is Q10's job; until then it stays in the file.
2. **No author or time on elements in v0.1.** If v0.2 adds `author`, older elements show "unknown author".
3. **Images:** the `image` type and `asset` are in the v0.1 schema, drawing comes in v0.2.

## If accepted, Turn 4 changes

- **Spec:** 2.5 (what is committed), 3.1 (erasing hides), 3.5 (deleted content stays in the file), 3.6 (`meta.schema`; no trimmed history).
- **Skills:** `nibroom-crdt` (this model and its rules), `nibroom-networking` (sender label, one store per member), `nibroom-testing`, `nibroom-security` (checking values), `verify`.
- **For other questions:** Q10 gets history trimming, image cleanup, and the clean export. The transport ADR gets the sender label.
- **ADR numbers:** ADR-005 becomes this element model, ADR-006 transport (was 005), ADR-007 persistence (was 006). Update spec 4.2 and the reference in `nibroom-crdt`.
