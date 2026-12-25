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
- Keep all CRDT calls behind one interface until the Phase 0 gate decides between `yjs_dart` and Rust `yrs`.
- Strokes and drags in progress go through Awareness, not the CRDT. Commit on pointer-up.
- Each user undoes only their own edits.
- Store snapshots plus recent updates, never an endless update log.

## Patterns
### Opening a `.nibroom` file for a board that already exists locally
Ask whether to merge or open a separate copy. A separate copy gets a new `boardId`.

## Anti-patterns
- Rebuilding a board from JSON under its old `boardId`: every element is duplicated on the next merge.

## Decisions that affect this
- ADR-001: Application stack. The CRDT library is still open.
- ADR-002: Board identity and keys

## Open questions
- Which CRDT library (ADR-003, planned)
- Element model (Q5)
- The spec's `updates` and `snapshots` tables use `session_id`, but a session is now one hosting run. They probably need `board_id` (ADR-005, planned)
