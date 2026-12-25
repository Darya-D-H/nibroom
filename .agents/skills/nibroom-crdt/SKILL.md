---
name: nibroom-crdt
description: Rules for board state, merging, and the .nibroom file. Apply when touching CRDT code, sync, import or export, or anything that copies a board.
---

# nibroom-crdt

## When to use
- Reading, writing, or merging board state
- Changing import, export, or "Save a copy"
- Changing what is synced, and when

## Rules
- `.nibroom` stores CRDT state, not only JSON. Two copies with the same `boardId` must merge without duplicating elements.
- A JSON import gets a new `boardId`. So does "Save a copy".
- A failed `member` proof never syncs local work, in either direction. Sync starts only after WELCOME.
- A board must always export to neutral JSON: elements, order, text, and metadata. That is the way out if the CRDT library ever has to change: export, then re-import. Don't rely on swapping libraries behind an interface; their data formats differ.
- Strokes and drags in progress go through Awareness, not the CRDT. Commit on pointer-up.
- Each user undoes only their own edits.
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
- ADR-001: Application stack. The CRDT library is still open.
- ADR-002: Board identity and keys
- ADR-003: Host migration

## Open questions
- Which CRDT library (ADR-004, planned)
- Element model (Q5)
- The spec's `updates` and `snapshots` tables use `session_id`, but a session is now one hosting run. They probably need `board_id` (Q10; ADR-006, planned)
