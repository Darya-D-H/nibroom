# Nibroom — Discussion Guide

## Purpose

This document is a protocol for reviewing and pressure-testing the Nibroom
specification before implementation. It is **not** a product specification.
Its goal is to surface risks, contradictions, and under-designed areas
*before* code is written — and to capture the resulting decisions as ADRs
and agent skills so they persist into the build phase.

The product source of truth is `Nibroom-Spec-v1.md`. This guide governs
*how* we talk about it and *where* the conversation's outputs go.

### The four artifacts

| Artifact | Role | Format | Lives at |
|---|---|---|---|
| Spec | Product source of truth | Markdown | `Nibroom-Spec-v1.md` |
| Guide (this file) | Review protocol | Markdown | `Nibroom-Discussion-Guide.md` |
| ADR | Records a single decision | Markdown | `docs/adr/ADR-NNN-<slug>.md` |
| Skill | Institutional knowledge the coding agent reads on every task | Markdown with YAML frontmatter | `.agents/skills/<name>/SKILL.md` |

Skills are the payoff. An ADR is a decision; a skill is the *rule* derived from
that decision, phrased so the coding agent applies it automatically in every future
task in this repo.

---

## Conversation protocol

The review proceeds in turns. Each turn has a specific purpose and a specific
deliverable. Do not advance to the next turn until the current one produces
its deliverable.

### Turn 1 — Critique

**Purpose:** Find where the spec is wrong, thin, or internally inconsistent.

**Deliverable:**
- The 3 riskiest assumptions in the spec
- Any internal contradictions
- The one change you'd make to the stack decision, and the trade-off it implies
- The single hardest engineering problem ahead

**Skills created:** none. Critique is diagnosis, not decision.

**Constraint:** no building, no code, no full plan. This turn is about
diagnosis, not treatment.

### Turn 2 — Deep design

**Purpose:** Design one hard problem in detail.

**Pick one problem** from the Open Questions Catalog below.

**Deliverable:**
- A diagram or state machine
- A protocol description
- Failure modes
- The smallest spike that would prove the design

**Skills created:** none yet — design is not decided until Turn 4.

**Constraint:** design, not production code. The spike comes next.

### Turn 3 — Spike

**Purpose:** Prove the Turn 2 design with the smallest runnable thing.

**Deliverable:**
- The smallest runnable artifact that proves the design
- The test that asserts it works
- A report on what worked and what didn't

**Skills created:**
- `nibroom-testing` — first time a spike produces a test (contains the
  convergence property test pattern, the fault-injection harness setup, and
  the platform smoke checklist as it accumulates)
- `verify` — first time a runnable spike exists (contains the exact commands
  to build, run two clients, assert sync, and run pen fixture tests)

**Constraint:** minimize scope. A spike is not a feature. Do not expand
beyond what Turn 2 asked for.

### Turn 4 — ADR + Skill

**Purpose:** Record the decision from Turns 2–3 as an Architecture Decision
Record, and update any skill whose domain the decision touches.

**Deliverable:**
1. An ADR file at `docs/adr/ADR-NNN-<slug>.md` in standard format:
   Title, Status, Context, Decision, Consequences (positive, negative, risks),
   Alternatives considered.
2. A skill update **if and only if** the decision maps to a skill domain
   (see the Skill Trigger Table below). If a skill does not exist yet, create
   it using the `SKILL.md` template in this guide. If it exists, append the
   new rule and reference the ADR.

**Skills created/updated:** per the Skill Trigger Table. If no row matches,
say so explicitly — "no skill affected" — so the absence is recorded.

### Turn 5 — Next problem

**Purpose:** Return to Turn 2 with the next hard problem from the catalog.

Repeat Turns 2–5 until every catalog item has a decision or a documented
deferral reason.

### Turn 6 — Skill audit

**Purpose:** Final pass to ensure every skill in the catalog exists, is
populated, and has no internal contradictions.

**Deliverable:**
- A status table: every skill in the catalog, with either "exists and populated"
  or "missing — reason for deferral"
- For each missing skill: create it now, with whatever content is available
  (use "Open questions" section for unresolved items)
- A cross-check: every ADR is referenced by at least one skill, or is noted
  as "not skill-relevant"
- A final `verify` skill run: the exact commands to prove the project works
  end to end

**Skills created:** any that are missing (`nibroom-architecture` should be
created here at the latest if not earlier).

---

## Open Questions Catalog

These are **genuinely under-designed areas** in the spec. They are
intentional deferrals — not defects — but they must be designed before
implementation begins.

### Q1 — CRDT choice and maturity
**Answered (2026-12-25):** Loro 1.21.3, through our fork of `loro_crdt`. See
[ADR-004](docs/adr/ADR-004-crdt.md).

### Q2 — Pen latency budget
**Answered (2026-12-26):** 95% of stroke-starts show ink within 3 frames + 5 ms of
pen-down. See [ADR-001](docs/adr/ADR-001-stack.md#pen-input) and the
[design](docs/design/Q2-Q8-pen.md).

- What is the latency budget breakdown: OS → Stylet → Flutter → Canvas → display?
- Where does Flutter lose the most milliseconds?
- What exactly is the 30 ms target: end-to-end, or touch-down to first frame?
- How do predicted points reconcile visually with definitive points without a visible jump?

### Q3 — Host migration
- How does host election work?
- What happens if the host dies mid-stroke-commit?
- Who owns persistence after migration?
- Is state handoff a full doc transfer or a version-vector diff?

### Q4 — Discovery fallback
- mDNS fails on guest Wi-Fi and AP isolation. What does the fallback UX look like?
- How does a non-technical user join when discovery fails?
- What is shown on the host screen to make manual `IP:port` entry trivial?

### Q5 — Canvas element model
**Answered (2026-12-25):** a map of elements plus a list of ids for the z-order;
deleting hides, never removes. See
[ADR-005](docs/adr/ADR-005-element-model.md).

### Q6 — MVP scope
**Answered (2026-12-27):** Windows and Android first, a shorter feature list, and
"Host this board" in v0.1. See the [design](docs/design/Q6-mvp-scope.md) and spec
Section 3.1.

- If we had to ship in 3 weeks instead of 8, what would you cut first?
- What would you refuse to cut?
- What is the smallest demo that proves the product is worth building?

### Q7 — Board identity and key establishment
**Release blocker:** the code is public, so no version ships without a PAKE
(SPAKE2) or a strong key inside the QR code.

- What is the board's identity — host-generated UUID, content hash, or
  derived from something?
- What secret feeds HKDF? If it's the 6-digit PIN, anyone recording the
  handshake can brute-force a million values offline in seconds. That needs
  a PAKE (SPAKE2) or a strong key inside the QR code.
- How does the key survive host migration?
- Does the `.nibroom` file include the key, or is it re-derived on reopen?
- How does a reconnecting client prove it's rejoining the same board?

### Q8 — Stylet dependency risk and fallback
**Answered (2026-12-26):** our fork of Stylet with three fixes, and Flutter's own
pen events as the fallback. See [ADR-001](docs/adr/ADR-001-stack.md#pen-input).

- What is the per-platform native-bridge fallback, and what's the minimum
  pen feature set it must cover?
- What's the timeline cost if Stylet fails on one platform in Phase 2?
- Which pen features are non-negotiable for MVP vs. nice-to-have?

### Q9 — Open-source governance and licensing
- License choice: **decided for now (2026-12-25): Apache-2.0.** Reasons: the
  patent grant matters for a security-adjacent protocol app, the license grants
  no rights to the Nibroom name (Section 6), and it is App Store-compatible.
- Deferred: open core, governance, and DCO/CLA (the questions below)
- Open core with paid tier, or fully open?
- If open core, which features are paid (cloud sync, SSO, audit log)?
- Governance: BDFL, foundation, collective?
- DCO or CLA for contributions?
- Name check for "Nibroom": done 2026-12-25. No match on GitHub, npm, the US
  trademark search, or .com/.dev/.app. EU and other trademark registers are
  not checked yet; check them before public launch.
- `SECURITY.md` and public threat model document — required?

### Q10 — Persistence design (input to ADR-007)
**Answered (2026-12-26):** one SQLite database keyed by `board_id`, numbered
updates, and two verified snapshots. Cleaning up deleted elements waits for v0.2. See
[ADR-007](docs/adr/ADR-007-persistence.md).
- Schema: `board_id` vs `session_id` as primary key. Updates and snapshots
  must survive host migration without splitting history.
- Compaction policy: snapshot every N updates or on idle — what's N,
  who owns it, what happens on host migration mid-compaction?
- Migration: when a new host takes over, do they fetch the old host's
  snapshot history, or start fresh from their local CRDT doc?
- Asset storage: content-addressed by SHA-256 — where do hashes live,
  how are assets garbage-collected?
- Import/export: JSON import gets new `board_id` (Q7 rule); `.nibroom` keeps
  `board_id` — how does the import path enforce this?
- Deleted elements stay in the file and history only grows (ADR-005). How are
  they cleaned up without refusing the edits of members who were offline?
- Size limit: 100,000 elements took 3.2 s to load and 1.2 GB of memory.
- Encryption at rest: v0.2 passphrase — what does it encrypt, how does
  it interact with `board_id`?

---

## Skill Catalog

Seven skills. Each one is a `.agents/skills/<name>/SKILL.md` file in the repo.
The coding agent reads them automatically on every task. They encode the rules,
patterns, and anti-patterns that the review decides on.

### `nibroom-architecture`
**Purpose:** Stack constraints, ADR index, "don't use X because Y" rules.

**Contains:**
- The stack decision: Flutter + Stylet + Loro + SQLite, and why
- The ruled-out options (Tauri, RN, MAUI) and the specific reason each was rejected
- The pivot from Tauri → Flutter and what was traded
- A one-line index of every ADR in `docs/adr/`
- Hard constraints from Section 2 of the spec, phrased as rules
- "Ask before adding a dependency" — every new dependency needs an ADR

**First created in:** before Turn 2, with the project's working rules. Expanded in
Turn 4 as ADRs are decided.

### `nibroom-crdt`
**Purpose:** Loro patterns: ephemeral state vs. committed updates,
undo scope, snapshot policy.

**Contains:**
- The rule: in-progress strokes and drags go through **`EphemeralStore`**, never
  the board document. Commit on pointer-up. Predicted points are never sent.
- The rule: each user undoes only their own edits. Loro's `UndoManager` records
  only local ones.
- The rule: snapshots + tail log, never unbounded update logs.
- The element model decided in Q5 (plain values vs. one `LoroMap` per element)
- The version-vector handshake on reconnect
- The way out of Loro: export to neutral JSON, then re-import (tested)
- The upgrade policy for the `loro_crdt` fork (ADR-004)

**First created in:** Turn 4 (after ADR-002, for the `.nibroom` and sync rules). Expanded after
the CRDT ADR, ADR-004.

### `nibroom-pen`
**Purpose:** Stylet integration, palm rejection state machine, prediction
reconciliation.

**Contains:**
- The pipeline: OS event → Stylet → PenInputController → StrokeBuilder →
  ephemeral state → commit on pointer-up
- The rule: pen input goes through Stylet, never hand-rolled platform extraction
- Palm rejection state machine: OS palm rejection + app-level pen-only mode
- Prediction reconciliation: how predicted points and definitive points
  coexist visually without a jump (answer from Q2)
- The pressure curve and stroke simplification (RDP) rules
- Device-specific notes (Apple Pencil double-tap/squeeze, S-Pen side button,
  Wacom barrel rotation, hover preview)

**First created in:** Turn 4 (after the pen spike) or Turn 6.

### `nibroom-networking`
**Purpose:** mDNS TXT schema, join handshake, WS message types, reconnect
version-vector flow, host migration protocol.

**Contains:**
- mDNS TXT record schema (`_nibroom._tcp.local`, fields, port)
- Join handshake: key exchange → approval (new members) → version-vector exchange
- WebSocket message types (envelope format, message kinds, versioning)
- Reconnect flow: version-vector diff, no full-state transfer after first connect
- Discovery fallback (from Q4): manual IP:port, QR code, what the host shows
- Host migration protocol (ADR-003): tap to host, split-brain rules, mid-stroke
  commit behavior

**First created in:** Turn 4 (after ADR-002). Expanded after ADR-003 host
migration, ADR-006 transport, and Q4.

### `nibroom-testing`
**Purpose:** Convergence property tests, fault-injection harness, platform
smoke checklist.

**Contains:**
- The convergence property test pattern: same random edit sequence applied to
  N documents in different orders, assert identical final state by
  comparing the exported JSON
- The fault-injection harness setup (`toxiproxy` / `tc netem` on loopback)
- The pen fidelity test matrix (pressure, tilt, hover, palm rejection,
  predictions) — what must pass on iPad, Galaxy Tab, Surface, Wacom
- The platform smoke checklist (build, launch, basic draw, join on every
  platform)
- The security test list (wrong PIN, replay, tampered ciphertext, unauthorized
  join)

**First created in:** Turn 3 (first spike that produces a test).

### `nibroom-security`
**Purpose:** Session key derivation, approval gate, no-internet invariant,
kick/block rules.

**Contains:**
- Traffic key derivation: HKDF from the CPace output (ADR-002)
- The rule: every new member needs host approval, PIN alone is insufficient
- The rule: no outbound internet calls in the core product — verifiable by
  firewall test
- The rule: discovery is opt-in and passive; no port scanning, no ARP sweeps
- Kick/block: replace the board key, PIN, and QR code
- The audit log (v0.3): join/leave/kick events, local only
- Encrypted transport: AES-GCM, new traffic keys per connection

**First created in:** Turn 4 (after a security-related ADR) or Turn 6.

### `verify`
**Purpose:** End-to-end self-verification — the commands that prove the
project works.

**Contains:**
- Build commands per platform (Windows, macOS, Linux, Android, iOS)
- The loopback harness command: run two clients, assert sync of a stroke and
  a sticky note
- The pen fixture test command
- The convergence property test command
- The security test command
- What "passing" means for each (exit codes, expected output, thresholds)

**First created in:** Turn 3 (first runnable spike). Refined in Turn 6.

---

## Skill Trigger Table

Use this to decide whether a Turn 4 ADR updates a skill.

| Decision domain (from the ADR / Q catalog) | Skill to update |
|---|---|
| Stack choice, dependency additions, ruled-out options | `nibroom-architecture` |
| CRDT library, element model, sync protocol, undo scope, snapshot policy | `nibroom-crdt` |
| Stylus pipeline, palm rejection, prediction, pressure, RDP simplification | `nibroom-pen` |
| mDNS, join handshake, WS protocol, reconnect, discovery fallback, host migration | `nibroom-networking` |
| Test harness, property tests, fault injection, platform smoke, pen fixtures | `nibroom-testing` |
| Key derivation, approval gate, no-internet invariant, kick/block, encryption | `nibroom-security` |
| Build commands, loopback harness, verification steps | `verify` |
| Export formats, templates, accessibility, UI layout | **No skill affected** — say so explicitly |

When a Turn 4 ADR has no matching row, write "no skill affected" in the ADR's
consequences section so the absence is recorded and the Turn 6 audit can
confirm every ADR has been accounted for.

---

## `SKILL.md` template

Every skill file uses this structure. YAML frontmatter is required by
the coding agent — `name` and `description` are both mandatory.

```markdown
---
name: nibroom-<domain>
description: <one sentence — when the coding agent should apply this skill>
---

# nibroom-<domain>

## When to use
- <trigger condition 1>
- <trigger condition 2>

## Rules
- <hard rule 1>
- <hard rule 2>

## Patterns
### <pattern name>
<description, with a small code example if useful>

## Anti-patterns
- <what not to do, and why>

## Decisions that affect this
- ADR-NNN — <title> — <one-line summary>

## Open questions
- <unresolved item, if any>
```

**File layout in the repo:**

```
.agents/
  skills/
    nibroom-architecture/
      SKILL.md
    nibroom-crdt/
      SKILL.md
    nibroom-pen/
      SKILL.md
    nibroom-networking/
      SKILL.md
    nibroom-testing/
      SKILL.md
    nibroom-security/
      SKILL.md
    verify/
      SKILL.md
```

---

## Conversation discipline

- **Do not drift into execution.** Every turn ends with a decision or a
  deliverable, not a "next steps" list.
- **Record decisions as ADRs.** If a turn produces a design decision, that
  decision becomes an ADR before the next turn starts.
- **Update skills in Turn 4, not later.** If an ADR touches a skill domain and
  you defer the update, the skill drifts and the Turn 6 audit has to
  reconstruct the decision from memory. Do it in the same turn.
- **One problem per turn.** Deep design on one thing beats shallow design on five.
- **Prefer spikes over plans.** When a design is uncertain, ask for the
  smallest runnable thing that proves or disproves it.
- **Flag contradictions explicitly.** If a turn's answer contradicts the spec,
  ask for an ADR update rather than a silent change.
- **Reference by section.** When citing the spec, use the section number
  (e.g., "Section 2.6") rather than paraphrasing.
- **Skills are versioned with the repo.** Every skill lives in `.agents/skills/`
  and is committed alongside the code. It is not a chat artifact.
- **No agent attribution, anywhere.** No agent co-author trailers, no "Generated
  with" lines, and no attribution in commit messages, PR titles or bodies, or
  code comments. Every commit is authored by the maintainer's git identity. No
  agent-specific instruction or config file is committed. A local `commit-msg` hook backs this up, but git
  does not push hooks, so it protects only the clone it is installed in.
- **The agent automates; the maintainer approves what can't be undone.** The
  agent may run `git add`, `commit`, and `push`, `gh repo create`,
  `gh pr create`, and `gh api` without a manual step. It asks first before
  anything destructive or irreversible: force-push, history rewrite, deletion,
  or anything touching other repos.

---

## Turn prompt templates

Use these verbatim. They are deliberately short — the guide carries the context.

### Turn 1 prompt

```
Start Turn 1 (Critique) from the Discussion Guide.

Give me:
- The 3 riskiest assumptions in the spec
- Any internal contradictions
- The one change you'd make to the stack decision, and the trade-off it implies
- The single hardest engineering problem ahead

Be specific. Reference section numbers from the spec. If you think the spec
is wrong about something, say so directly and explain why.

No building. No full plan. Just the critique.
```

### Turn 2 prompt

```
Turn 2 (Deep design). Design the following problem from the Open Questions
Catalog:

Problem: [e.g., Q3 — Host migration and host election protocol]

Give me:
- A diagram or state machine
- A protocol description
- Failure modes
- The smallest spike that would prove the design

Do not write production code. Design first.
```

### Turn 3 prompt

```
Turn 3 (Spike). Build the smallest runnable thing that proves the Turn 2 design.

Constraints:
- Minimize scope. This is a proof-of-concept, not a feature.
- Include the test that proves the design works.
- Report what worked and what didn't.

Also create or update the `nibroom-testing` and `verify` skills per the
Skill Catalog and SKILL.md template in the Discussion Guide. If this is the
first runnable spike, both skills should be created now.

Do not expand scope beyond the spike.
```

### Turn 4 prompt

```
Turn 4 (ADR + Skill). Write an ADR recording the decision from Turns 2–3,
and update any skill whose domain the decision touches.

ADR:
- Format: Title, Status, Context, Decision, Consequences (positive, negative,
  risks), Alternatives considered
- File path: docs/adr/ADR-NNN-<slug>.md

Skill update:
- Check the Skill Trigger Table in the Discussion Guide.
- If a row matches: update the skill (or create it using the SKILL.md
  template if it does not exist yet). Reference the ADR in the skill's
  "Decisions that affect this" section.
- If no row matches: write "no skill affected" in the ADR's consequences
  section and say so in your reply.
```

### Turn 5 prompt

```
Turn 5 (Next problem). Return to Turn 2 with the next item from the Open
Questions Catalog.
```

### Turn 6 prompt

```
Turn 6 (Skill audit) from the Discussion Guide.

Produce:
- A status table: every skill in the Skill Catalog, with "exists and
  populated" or "missing — reason for deferral"
- Create any missing skill now (use the SKILL.md template)
- A cross-check: every ADR in docs/adr/ is referenced by at least one skill,
  or is noted as "not skill-relevant"
- A final `verify` skill run: the exact commands to prove the project works
  end to end

If any skill has open questions, list them explicitly rather than leaving
them blank.
```

---

## When to exit the review

The review is done when:

- Every Open Question in the catalog has either a decision or a documented
  reason for deferral
- Every hard design problem has an ADR at `docs/adr/`
- Every skill in the Skill Catalog exists at `.agents/skills/<name>/SKILL.md`
  and is populated (open questions allowed, blank sections not allowed)
- Every ADR is referenced by at least one skill, or is explicitly noted as
  "not skill-relevant"
- The `verify` skill can be run end to end and passes
- MVP scope is confirmed or reduced

If the conversation starts looping on the same question, that is a sign the
question is not actually resolved. Go back and ask for the ADR, then the skill
update.

---

## What this guide is not

- Not a product specification — that is `Nibroom-Spec-v1.md`.
- Not a substitute for engineering judgment.
- Not exhaustive — new questions will emerge during the conversation and
  should be appended to the Open Questions Catalog as they arise. New skill
  domains may also emerge; add them to the Skill Catalog and Trigger Table
  before the Turn 6 audit.