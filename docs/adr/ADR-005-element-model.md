# ADR-005: Canvas element model

**Status:** Accepted. The Q5 spike passed, with doubled text accepted as a known limitation. Its other blocker, a crash, is fixed in `v0.1.2` of our `loro_crdt` fork.
**Date:** 2026-12-25

## Context
Several people edit the same board at once, some of them offline. Their edits must merge without losing work, and undo must cover only a person's own edits. Anyone with the board key can send any update, including a kicked member (ADR-002), so readers can't trust what arrives.

ADR-004 chose Loro. This ADR decides how a board is stored in it. The field lists, reading rules, and measurements are in the [Q5 design](../design/Q5-element-model.md). The code is in [`spike/q5`](../../spike/q5).

## Decision

**Option 2: element data in a map, z-order in a separate list of ids.**

```
meta      LoroMap           schema, title
elements  LoroMap           id -> LoroMap (one per element)
order     LoroMovableList   ids, back to front
```

- **Delete sets `deleted: true`.** Delete wins over edits made at the same time, and undo can bring the element back with those edits. Nothing is ever removed from `elements` or `order`.
- **Deleted content stays in the file.** Cleaning it up comes in v0.2 ([ADR-007](ADR-007-persistence.md)).
- **Creating an element takes two commits.** The first adds it hidden and is not recorded for undo; the second shows it. With one commit, undoing a creation loses what others typed in the element.
- **No author or timestamps in v0.1.** v0.2 can add them. Older elements then show "unknown author".
- **Images:** the `image` type is in the v0.1 schema, with the hash in the field `asset`. Drawing images comes in v0.2.
- **Ids** are 128 random bits, like `boardId` (ADR-002). For one million elements, the chance of any collision is about 1.5 × 10⁻²⁷ (calculated).
- **Fields per type** (stroke, shapes, sticky note, text, image) are in the [design, section C](../design/Q5-element-model.md#c-schema).
- **Unknown types and fields are kept.** Apps write single fields, never a whole element.
- **Readers check every value and never repair the document.** Bad elements are skipped; the rest is drawn.
- **Ephemeral state:** one `EphemeralStore` per member, with a timeout of one year. We remove members ourselves. With Loro's default of 30 seconds, a device whose clock is further behind than that is invisible to everyone.

### Rendering note (2026-12-26)
The storage decision above doesn't change. This records how the canvas draws it, from the [pen spike](../design/Q2-Q8-pen.md#finished-ink-must-be-kept-as-an-image).

- **Finished strokes are drawn into one image**, and each frame draws that image plus the stroke in progress. With 500 strokes, first ink went from 96 ms to about 10 ms (medians, measured with a simulated pen at 144 Hz).
- **The image is a cache, not data.** Loro still holds every point of every stroke. That is what syncs and is saved.
- **The cost:** changing one finished stroke, such as its color or undoing it, means drawing the image again. So does an edit from someone else.
- **Open, for Phase 1:** pan and zoom need the image redrawn, or a cache that knows the zoom level. The spike did neither.

## Results

Measured on one Windows desktop with Loro 1.21.3.

| Test | Result |
|---|---|
| A. Concurrent edits, all six scenarios | PASS |
| B. Convergence, 200 + 200 random sessions | PASS: all boards equal, nothing lost. One letter doubled in the second 200 |
| C. Undo: single edit, after reconnecting, after remote edits, of a new element, of a delete | PASS |
| D. Z-order in a `LoroMovableList`, ids only | PASS |
| E. Text: two people typing at once | PASS |
| E. Text: both erase the same letters, both undo | **FAIL**, the letters come back twice. Accepted, see Risks |
| F. Unknown type, unknown field, missing field | PASS |
| G. Ephemeral state and wrong clocks | PASS, with 2 ms between writes and the one-year timeout |
| H. Size: a new member loads 10,000 elements | 0.3 s, 71 MB of memory |
| H. Size: 50,000 elements | 0.9 s, 333 MB |
| H. Size: 100,000 elements | WARNING: 3.2 s, and 1.2 GB after reading every element |
| I. Both delete the same element | WARNING: neither undo restores it |
| Hostile values | PASS, except the crash below |
| Hostile values: a value nested thousands of levels deep | **FAIL** with fork `v0.1.1`: the app crashed. PASS with `v0.1.2` |
| JSON export and rebuild | PASS |
| Two processes over the Q7 connection | PASS |

Two sabotaged versions of the model fail 6 and 4 tests, so the tests notice when the rules are broken.

## Consequences

**Positive**
- Edits to different fields of one element all survive, also when someone deletes it.
- Loro merges reorders. We write no ordering code.
- New types and optional fields need no migration.

**Negative**
- Boards only grow. A half-deleted board is as large as a full one (10.7 MB), and history grows with every edit.
- The two-commit rule and the "never remove" rule are ours to keep. Loro doesn't enforce them.

**Risks**
- **Doubled text:** if two people erase the same letters at the same time and both undo, the letters come back twice. It happened once in 3,156 undos and redos in the random sessions, too few to call it a reliable rate. Nothing is lost. **Accepted as a known limitation.** A test tagged `known-issue` states the right behavior and is skipped.
- **Both delete the same element:** neither person's undo brings it back. Nothing is lost; the element is still in the file.
- **Ephemeral writes:** Loro silently drops a second write to the same key in the same millisecond. Leave 2 ms between them, timed with a stopwatch, not the system clock.
- **Undo skips replaced changes:** if someone has overwritten your last change, undo skips it and undoes the step before. That can hide a note you just made. The app should show what an undo did.
- **Large boards:** 100,000 elements are too slow and use too much memory. ADR-007 sets provisional size limits.
- **Deleted content and history:** both stay in the file. "Save a copy" makes a clean board (ADR-007).
- **The fork:** we depend on `loro_crdt` `v0.1.2`, which now also fixes a bug in the binding. Every upstream update has to keep that fix. See ADR-004.
- **Schema changes** were tested by limiting which types and fields an app knows. There is no real v0.2 to test against yet.
- **Not tested:** phones, any system other than Windows, drawing, `meta.schema`, and `pressure` or `tilt` data of the wrong length.

**The crash and its disclosure**

An update with a value nested thousands of levels deep, about 40 KB, crashed the app, and again each time the board was opened. The cause was unlimited recursion where the binding reads values. Loro's core is not affected. A stack overflow can't be caught, so the rule "catch the error and reload" doesn't help here.

- **Fix:** below 128 levels, values read as null. Published in the fork on 2026-12-25, tag `v0.1.2`, with a test.
- **Upstream:** the author was notified by email on 2026-12-26, because the upstream repository has no private reporting. The crash also happens in the published 0.1.0 (tested).

## Alternatives considered
- **Option 1, z-order as a number in each element:** when two people reorder at once, elements can get the same number, and one person's change wins. Rejected.
- **Option 3, one `LoroMovableList` of element maps:** every edit must first find the element's position, which moves while others reorder. Rejected.
- **Really removing deleted elements:** loses edits made at the same time, also after undo. Rejected.
- **Edits win over delete:** a deleted note would reappear because someone was still typing in it. Rejected.
