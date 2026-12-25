---
name: nibroom-crdt
description: Rules for board state, merging, and the .nibroom file. Apply when touching CRDT code, sync, import or export, or anything that copies a board.
---

# nibroom-crdt

## When to use
- Reading, writing, or merging board state
- Changing import, export, or "Save a copy"
- Changing what is synced, and when
- Upgrading Loro or the `loro_crdt` fork

## Rules

**Library**
- Loro 1.21.3 through our fork, `github.com/Darya-D-H/loro_crdt`. Depend on a tag (now `v0.1.2`), never a branch. Don't use the pub.dev package: it contains Loro 1.16.2, where a damaged update can break an open board.
- Keep the fork minimal. It now contains three small edits (two Loro version numbers and one character), the limit on nested values, and two tests (damaged updates, nested values). Keep the limit when merging from upstream.
- Phase 1 reminder: the fork's prebuilt web module still contains Loro 1.16.2. Rebuild it before any web client work.
- Upgrade at once for a security fix, and for a bug that affects Nibroom. Any other Loro release needs a reason. Cherry-pick relevant upstream fixes. Run the whole Q1, Q5, and Q10 suites every time (`verify`).
- Never modify Loro's MPL-2.0 libraries (`imbl`, `imbl-sized-chunks`). When a Loro upgrade changes them, update `NOTICE`.
- Sticky note text is `LoroText`. Positions are UTF-16, as in Flutter.

**Element model (ADR-005)**
- `elements` is a `LoroMap` from id to one `LoroMap` per element. `order` is a `LoroMovableList` of ids, back to front. Refer to elements by id, never by position. Fields per type: `docs/design/Q5-element-model.md`, section C.
- Delete by setting `deleted: true`. Delete wins over edits, and undo can bring the element back. **No code path removes an element or an entry in `order`.** Cleaning up deleted content waits for v0.2: `K_b` is the only sign of membership, so we can't know that everyone has seen a delete (ADR-007).
- Create in two commits: first the complete element with `deleted: true` and origin `new`, which the undo manager ignores; then `deleted: false`. One commit loses other people's text on undo.
- Write single fields, never a whole element. Keep unknown types and fields; draw an unknown type as a grey box.
- Check every value when reading. Skip bad elements, and never repair the document.
- No author or timestamps in v0.1. The `image` type is in the schema (hash in `asset`); drawing it comes in v0.2.
- Set the undo manager's `mergeInterval` to zero. One commit is one undo step.
- Undo skips a change that someone has overwritten, and undoes the step before. The app should show what an undo did.
- Known limitation: if two people erase the same letters at once and both undo, the letters come back twice.
- Update only what changed on screen. Reading 10,000 elements takes about 0.2 s.

**Saving (ADR-007)**
- **Always generate a fresh Loro peer id when a board opens. Never persist or reuse a peer id across opens.** After a lost save, reuse causes silent divergence: two boards become different, and both believe they're in sync. After a restart, reuse lets a single undo remove the whole earlier session.
- The id comes from a random token that is also made fresh at each opening (`nibroom-networking`). There is no second, permanent device id.
- Undo doesn't survive closing the app, because Loro keeps it in memory (v0.1 limitation). Don't reuse a peer id to get it back.
- Number updates per board (`seq`), and store with each one which Loro edits it holds (`ops`).
- **Never compact past a gap.** Compact only up to the last update before the first one that is missing, or whose edits the open board doesn't have. Loro leaves held-back edits out of its exports, so compacting past a gap loses them. Continue after a sync has brought the edits.
- Keep the newest two verified snapshots or more, and load the newest one that works. Verified means loaded from, or read back and checked. Never delete a good snapshot in favor of a damaged one.
- "Save a copy" makes a new `boardId`, a new `K_b`, and holds only what is visible: no history, no deleted elements. Copy elements directly, not through JSON.
- Size limits count bytes with history: warn at 50 MB, add nothing new at 100 MB, stop syncing at 200 MB. Provisional until phones are tested.
- **Memory is several times the board's size.** 40 MB of edits took about 300 MB more memory (measured), or 7.5 times (calculated), and the ratio varied from about 4 to 9. A 53 MB board took 333 MB after opening and 633 MB after reading every element (measured in Q5). The limits were set against file size, so they may have to come down (ADR-007).

**Board data**
- `.nibroom` stores CRDT state, not only JSON. Two copies with the same `boardId` must merge without duplicating elements.
- A JSON import gets a new `boardId`. So does "Save a copy".
- A failed `member` proof never syncs local work, in either direction. Sync starts only after WELCOME.
- A board must always export to neutral JSON: elements, order, text, and metadata. That is the way out if the CRDT library ever has to change: export, then re-import. The spike tested elements, order, and text; metadata doesn't exist yet. Don't add an interface to swap libraries; their data formats differ.
- Strokes and drags in progress, cursors, and presence are ephemeral state. They go through `EphemeralStore`, not the board document. Commit on pointer-up.
- `EphemeralStore` silently drops a second write to the same key in the same millisecond. Leave 2 ms between them, timed with a `Stopwatch`; on Windows, Dart's clock can differ from Loro's. See `spike/q5/lib/presence.dart`.
- `EphemeralStore` compares the sender's clock with ours. With the default timeout of 30 seconds, a device with a slow clock is invisible. Use one store per member with a one-year timeout, and drop it when the member leaves.
- Each user undoes only their own edits. Loro's `UndoManager` does this, also after syncing with others. Undo history is not saved with the board.
- If importing an update fails, follow the damaged-update rule in `nibroom-security`.
- Snapshots belong to one device. A new host starts from its own copy and never fetches the old host's.
- Download images when they appear, not only when they scroll into view, so that more than one device has each image. Images are not part of the CRDT state.
- Forward an update only if it changed the local document. This is what stops loops between linked hosts. Test it with three hosts; two can't form a loop.

**Comparing boards (ADR-006)**
- Hash the content as JSON with sorted keys, without empty top-level lists and maps. Loro shows those only on devices that have read them.
- Never hash an export: equal boards can export to different bytes.
- Compare after each sync, and after 2 quiet seconds, at most every 30 seconds.
- Versions differ (transient): sync, no alert. Versions equal and hashes differ (persistent): alert, because no sync will fix it.
- `UsedOpID` on import means that two edits share an id. Treat it as a persistent mismatch.

## Patterns
### Opening a `.nibroom` file for a board that already exists locally
Ask whether to merge or open a separate copy. A separate copy gets a new `boardId`.

## Anti-patterns
- Rebuilding a board from JSON under its old `boardId`: every element is duplicated on the next merge.

## Decisions that affect this
- ADR-001: Application stack
- ADR-002: Board identity and keys
- ADR-003: Host migration
- ADR-004: CRDT library. Loro, the fork, the upgrade policy, and MPL-2.0
- ADR-005: Canvas element model
- ADR-006: Transport and discovery
- ADR-007: Persistence

## Open questions
- Cleaning up deleted content and history (v0.2), and size limits for phones
- Keep the fork or write our own binding, if upstream is still quiet by v0.2
