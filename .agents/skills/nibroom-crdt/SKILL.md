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
- Loro 1.21.3 through our fork, `github.com/Darya-D-H/loro_crdt`. Depend on a tag (now `v0.1.1`), never a branch. Don't use the pub.dev package: it contains Loro 1.16.2, where a damaged update can break an open board.
- Keep the fork minimal: version numbers, what a new version needs to compile, and tests.
- Phase 1 reminder: the fork's prebuilt web module still contains Loro 1.16.2. Rebuild it before any web client work.
- Upgrade at once for a security fix, and for a bug that affects Nibroom. Any other Loro release needs a reason. Cherry-pick relevant upstream fixes. Run the whole Q1 suite every time (`verify`).
- Never modify Loro's MPL-2.0 libraries (`imbl`, `imbl-sized-chunks`). When a Loro upgrade changes them, update `NOTICE`.
- Sticky note text is `LoroText`. Positions are UTF-16, as in Flutter.

**Board data**
- `.nibroom` stores CRDT state, not only JSON. Two copies with the same `boardId` must merge without duplicating elements.
- A JSON import gets a new `boardId`. So does "Save a copy".
- A failed `member` proof never syncs local work, in either direction. Sync starts only after WELCOME.
- A board must always export to neutral JSON: elements, order, text, and metadata. That is the way out if the CRDT library ever has to change: export, then re-import. The spike tested elements, order, and text; metadata doesn't exist yet. Don't add an interface to swap libraries; their data formats differ.
- Strokes and drags in progress, cursors, and presence are ephemeral state. They go through `EphemeralStore`, not the board document. Commit on pointer-up.
- `EphemeralStore` can ignore a second write to the same key within one millisecond.
- Each user undoes only their own edits. Loro's `UndoManager` does this, also after syncing with others. Undo history is not saved with the board.
- If importing an update fails, follow the damaged-update rule in `nibroom-security`.
- Store snapshots plus recent updates, never an endless update log.
- Snapshots belong to one device. A new host starts from its own copy and never fetches the old host's.
- Download images when they appear, not only when they scroll into view, so that more than one device has each image. Images are not part of the CRDT state.
- Forward an update only if it changed the local document. This is what stops loops between linked hosts. Test it with three hosts; two can't form a loop.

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

## Open questions
- Element model (Q5). Draft: `docs/design/Q5-element-model.md`
- Keep the fork or write our own binding, if upstream is still quiet by v0.2
- The spec's `updates` and `snapshots` tables use `session_id`, but a session is now one hosting run. They probably need `board_id` (Q10; ADR-006, planned)
