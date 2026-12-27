# Nibroom — Technical & Product Specification v1.0

| Field | Value |
|---|---|
| Document version | 1.0 |
| Status | Approved for implementation |
| Audience | Engineering, design, QA, AI coding agents |
| Platforms | Windows, macOS, Linux, Android, iOS/iPadOS. v0.1 is released on Windows and Android (Section 3.1) |
| Primary stack | Flutter + Stylet + Loro + SQLite |
| Tagline | No internet. No accounts. No cloud. Open the app, start a board, everyone on the same Wi-Fi joins with a PIN — and pen input feels native on every device. |

---

## 1. Executive Summary

**Nibroom** is a local-first, LAN-native collaborative whiteboard for Windows, macOS, Linux, Android, and iOS/iPadOS, with first-class stylus input (Apple Pencil, S-Pen, Wacom, Windows Ink). It prioritizes:

- **No internet, no accounts, no cloud** in the core product.
- **Pen-first experience** — pressure, tilt, hover, palm rejection, eraser end, side buttons.
- **CRDT-based collaboration** — converges after offline edits, reconnects, and partitions.
- **Professional SDLC** — ADRs, test gates, CI/CD, platform matrix, agent skills for institutional knowledge.

**Recommended stack decision:** Flutter + Stylet + Loro + SQLite. Loro is a Rust CRDT library, used through a fork of the `loro_crdt` binding (ADR-004). Native networking in Rust can follow later. Of the options scored in Section 2.3, Flutter ranks highest and covers all five platforms with one codebase. Rust + WebGPU also covers all five (Section 2.2) but was not scored, because it means building the UI from scratch. Stylet and `loro_crdt` are both young packages; see Section 2.6.

**Why this idea is strong:**

- **Genuinely LAN-native**: presence + proximity is a social layer cloud whiteboards can't replicate.
- **Offline-first is a feature**, not a limitation — classrooms, workshops, and secure offices care.
- **Loro does the hard part** (convergence, reconnect, undo) so effort goes into UX, discovery, and desktop polish.
- **Clear MVP**: Windows and Android, one canvas, QR code or PIN join, save/export, and any member can take over hosting. Minimal loopback demo in ~1 week; MVP in 8–12 weeks.

---

## 2. Technology Decision: Cross-Platform + Pen

### 2.1 Requirements

| # | Requirement | Priority |
|---|---|---|
| R1 | Windows, macOS, Linux, Android, iOS/iPadOS. v0.1 is released on Windows and Android; the others follow one at a time | Must |
| R2 | Pressure, tilt, hover, barrel rotation, and an eraser control (physical eraser end where the pen has one — Surface Pen, Wacom — otherwise UI button + pen gesture) | Must |
| R3 | Apple Pencil double-tap/squeeze, S-Pen side button | Should |
| R4 | Palm rejection / pen-only mode | Must |
| R5 | Low pen-to-ink latency on tablet-class hardware | Must |
| R6 | Single codebase, shared business logic | Must |
| R7 | CRDT sync + offline merge | Must |
| R8 | Native file system, share sheet, system tray | Should |
| R9 | Keyboard shortcuts on desktop | Should |
| R10 | Scalable to mesh transport later | Could |

### 2.2 Options Evaluated

| Option | Platforms | Pen support | CRDT path | Verdict |
|---|---|---|---|---|
| **Flutter + Stylet** | Win, macOS, Linux, Android, iOS | **Best**: pressure, tilt, rotation, Apple Pencil gestures, predictions, device IDs | Loro 1.21.3 via our fork of `loro_crdt` | **Recommended** |
| **Tauri 2 + Web canvas** | Win, macOS, Linux, Android (iOS alpha) | Web Pointer Events; mobile pen latency is a known risk | Yjs (JS) mature | Good if web-first |
| **React Native + ink libs** | Android/iOS strong; Win/macOS weaker; Linux weak | Native ink on mobile (`react-native-inkpad`, PencilKit) | yrs via FFI | Not 5-platform |
| **.NET MAUI** | Android, iOS, macOS, Windows; **no Linux** | DrawingView/SignaturePad; no native InkCanvas; platform handlers needed | Custom | Ruled out (Linux) |
| **Rust + WebGPU** | All platforms | Good pen pressure | Loro | Viable, build UI from scratch |

### 2.3 Weighted Decision Matrix

| Criterion (weight) | Flutter | Tauri | RN | MAUI |
|---|---|---|---|---|
| 5-platform coverage (25%) | **5** | 4 | 2 | 3 |
| Pen fidelity (25%) | **5** | 3 | 4 | 3 |
| CRDT maturity (15%) | 4 | **5** | 4 | 3 |
| Single codebase (15%) | **5** | 4 | 3 | 4 |
| Ecosystem / hiring (10%) | 4 | 4 | 4 | 3 |
| Performance headroom (10%) | 4 | 4 | 4 | 3 |
| **Weighted total** | **4.65** | 3.90 | 3.35 | 3.15 |

### 2.4 Recommended Stack

| Layer | MVP choice | Scale-up path |
|---|---|---|
| UI framework | **Flutter 3.50.4** (Impeller renderer; ADR-001) | Same |
| Stylus input | **Stylet** via our fork (ADR-001), read from its native stream (`Stylet.instance.nativeMotions`) | Add native bridges for S-Pen air actions / Apple Pencil Pro haptics if needed |
| Canvas | **Custom `CustomPaint`** with viewport culling. Finished ink is kept as an image; a `RepaintBoundary` alone is not enough (ADR-005) | Add `flutter_gpu` / fragment shaders for brush effects |
| CRDT | **Loro 1.21.3** via our fork of `loro_crdt` (Rust via Dart FFI; ADR-004) | Same; our own binding if the fork becomes a burden |
| Discovery | **`bonsoir`** (mDNS/Bonjour, advertises and browses) + UDP broadcast fallback on every platform except iOS, where broadcast needs an Apple-approved entitlement | Same |
| Transport | WebSocket over LAN: ordered, on all five platforms, and one encrypted connection carries everything (ADR-006). The spike used `dart:io`; `web_socket_channel` can wrap it | WebRTC data channels for mesh (v0.4+) |
| Persistence | SQLite update log + snapshots (ADR-007): `sqflite` on Android/iOS/macOS, `sqflite_common_ffi` on Windows/Linux | Same schema, swap driver if needed |
| Board files | `archive` (reads and writes the `.nibroom` zip) | Same |
| Crypto | `cryptography` package (AES-GCM, HKDF) | Noise protocol via Rust FFI |
| Packaging | Flutter build per platform + `msix` / `dmg` / `AppImage` / APK / IPA | CI matrix (GitHub Actions) |

### 2.5 Pen Input Architecture

**Input pipeline (all platforms):**

```
OS native pen event
   │
   ▼
Stylet native bridge (C++/Kotlin/Swift per platform)
   │  pressure, tilt, orientation, barrel rotation,
   │  hover, double-tap, squeeze, predictions
   ▼
Stylet.instance.nativeMotions (Dart)
   │  every point; Flutter's own events if none arrive
   ▼
PenInputController
   │  pen-only mode, palm rejection state machine
   │  stroke stabilizer, pressure curve
   ▼
StrokeBuilder → EphemeralStore (in-progress)
   │
   ▼  on pointer-up
LoroDoc commit (elements map)
```

**Platform-specific notes:**

- **Windows:** Stylet uses `WM_POINTER` / `GetPointerPenInfo`; supports pressure, tilt, barrel buttons, eraser end, hover. No prediction: 60 Hz screens will feel slow (v0.1 limitation). Wacom tablets work natively on Windows and Wayland.
- **Android:** `MotionEvent` with `TOOL_TYPE_STYLUS`; `androidx.ink` is the modern ink API. Stylet exposes pressure, tilt, orientation, barrel rotation, buttons, hover, and predicted points. It has no S-Pen squeeze or double-tap.
- **iOS/iPadOS:** `UIPencilInteraction` bridge for Apple Pencil 2/Pro double-tap and squeeze; `PencilKit` is a separate drawing engine, so it can't speed up our canvas. Stylet exposes Apple Pencil predicted points and corrections separately from definitive input.
- **macOS:** Pointer Events via Flutter embedder; pressure/tilt available on tablet devices.
- **Linux:** Wayland tablet protocol; Wacom pressure, eraser, and barrel buttons work natively on Wayland. **Known risk:** Flutter 3.50 had a stylus latency regression on Linux/Wayland ([flutter/flutter#196705](https://github.com/flutter/flutter/issues/196705)) — pin and test Flutter versions.

### 2.6 Known Risks & Mitigations

| Risk | Mitigation |
|---|---|
| Flutter Linux/Wayland stylus latency regression in 3.50 ([flutter/flutter#196705](https://github.com/flutter/flutter/issues/196705)); the reporter says 3.47.9 was unaffected and 3.50.3 fixes it | Pin a known-good Flutter version (not 3.50.0–3.50.2); regression test on every upgrade. Disabling Impeller did not help the reporter |
| Flutter Impeller slower than Skia on Windows in some cases: startup ([flutter/flutter#191860](https://github.com/flutter/flutter/issues/191860)), blur ([flutter/flutter#191207](https://github.com/flutter/flutter/issues/191207)) | Benchmark on target hardware; allow `--no-enable-impeller` escape hatch |
| `loro_crdt` is a one-person binding whose author hasn't answered pull requests since November 2026 | We use our own small fork, with an upgrade policy (ADR-004). If upstream stays quiet by v0.2, keep the fork or write our own binding |
| The Loro binding is tested only on Windows, and has no prebuilt native binaries | CI for all five platforms in Phase 1. Contributors need Rust |
| Loro contains MPL-2.0 libraries that can't be removed | List them in `NOTICE`, include their license texts in releases, and never modify their files (ADR-004) |
| A hostile update built with detailed knowledge of Loro's format could crash the import; only random damage and a few crafted cases are tested | Catch the error, close the connection, and reload the last good copy. That can't catch a crash of the whole process; the one we found is fixed in our fork (ADR-005). Dedicated test in v0.2 |
| Stylet is a young, single-maintainer package (0.1.x) with unmerged fixes for native input on iPad ([#2](https://github.com/focale-editor/stylet/pull/2), [#3](https://github.com/focale-editor/stylet/pull/3)) and [Windows](https://github.com/focale-editor/stylet/pull/4) | Risk accepted: no mature cross-platform alternative exists. We use our own fork with the three fixes (ADR-001), and Flutter's own pen events when native data stops, with a warning. If Stylet fails on a platform in Phase 2, use a native bridge on that platform only (`UITouch` on iOS, plus `UIPencilInteraction` for double-tap/squeeze; `WM_POINTER` on Windows; `MotionEvent` on Android), covering only pressure, eraser end, and palm rejection |
| Flutter drops pen points: when the app is busy on Windows ([flutter/flutter#198864](https://github.com/flutter/flutter/issues/198864)), and grouped points on Android ([open fix](https://github.com/flutter/flutter/pull/196868)) | Draw from Stylet's native stream. In the Windows spike it kept 4,800 of 4,800 points; Flutter's events kept about 1,550 |
| CRDT performance at large board sizes | Snapshot + tail log from day one. Measured on a desktop: 10,000 elements load in 0.3 s and 50,000 in 0.9 s; 100,000 take 3.2 s and 1.2 GB of memory (ADR-005). Later runs on the same computer took 1.0 to 1.9 s for 50,000 (ADR-007). Provisional size limits: Section 3.6. Phones are untested |
| Boards only grow, because deleted elements and history stay | Size limits and "Save a copy" (ADR-007). Cleaning up comes in v0.2 |
| `sqflite` silently opens a database from a newer app version and resets its version number | The app refuses it (ADR-007) |
| mDNS blocked, but devices can still reach each other | Manual `IP:port` + QR fallback from day one |
| AP isolation blocks all device-to-device traffic, so manual `IP:port` and QR fail too | Hotspot fallback: one device runs a hotspot and the others join it. Working over guest Wi-Fi that isolates devices is a non-goal |
| Apple Pencil predicted points differ from definitive | Stylet separates predictions and corrections; never commit predictions to the CRDT |
| Palm rejection varies by OS | Implement pen-only mode (ignore touch drawing while pen is active; pan/zoom still work) + OS palm rejection; test on iPad, Galaxy Tab, Surface, Wacom |

---

## 3. Feature Catalog

### 3.1 MVP — v0.1 (must ship to validate the idea)

Scope decided on 2026-12-27; reasons in `docs/design/Q6-mvp-scope.md`. What is deferred is listed under v0.2 in Section 3.4.

**Session & discovery**
- Start session (host) with a board title.
- mDNS advertisement (`_nibroom._tcp.local`) with TXT records: protocol version, `boardId`, `sessionId`, title, host name, player count.
- Discover nearby sessions list with title, host, player count.
- Join via discovery, QR code, or manual `IP:port`. The QR code holds the address, `sessionId`, `boardId`, a secret, and the host's public key. Members who scan it need no new approval.
- The host screen always shows, in this order: QR code, address and PIN, and "Can't connect?" with written hotspot steps.
- Up to 16 people per board including the host, plus 5 waiting for approval (provisional).
- 6-digit PIN + host approval gate.
- Persistent "Visible on LAN" indicator with Stop button. Stop tells the members at once; they keep their copy and can host.
- Encrypted channel (AES-GCM with session key derived via HKDF). Frames of at most 64 KB. Above 200 frames or 2 MB per second, the host reads a connection more slowly.
- Loro peer ids come from a secret made each time the board opens, so nobody can claim someone else's (ADR-006).
- **Board comparison:** each member compares a hash of the board with the host, after each sync and when it is quiet. Differences that syncing fixes stay silent; others show "Your board differs from the host's."
- Encrypted heartbeat every 5 seconds; 15 seconds of silence means the host is lost.
- Graceful host-disconnect banner + local save. After 10 seconds without a verified host, the banner offers **Host this board** (ADR-003).

**Canvas core**
- Infinite canvas with pan/zoom (mouse wheel, trackpad pinch, two-finger touch).
- Freehand pen with **pressure-sensitive width**.
- **Tilt** is stored with each stroke, on pens that report it. Tilt-sensitive shading comes in v0.2.
- Eraser (stroke eraser; pixel eraser is v0.2).
- **Eraser end** support, on pens that have one.
- **Palm rejection** and pen-only mode.
- Shapes: rectangle, ellipse, line, arrow.
- Text boxes (plain text).
- Sticky notes with **collaborative text** (`LoroText`).
- Selection: single click, marquee.
- Move, resize.
- Z-order (bring forward/back).
- **Element model** (ADR-005): a `LoroMap` from id to one `LoroMap` per element, plus a `LoroMovableList` of ids for the z-order. No author or timestamps in v0.1. The `image` type is in the schema only; drawing images comes in v0.2.
- **Tombstone delete:** deleting hides an element and never removes it. Delete wins over edits made at the same time.
- Undo/redo **per user** (Loro's `UndoManager`, which records only local edits). Undoing a delete brings the element back, with edits others made meanwhile.
- Grid (toggle).

**Collaboration**
- **Basic presence:** a list of who is here, with a name and a color per person. People can change their name while connected.
- Everyone's pen starts in their own color, which shows who drew what. It isn't proof: anyone can pick another color, and elements store no author in v0.1 (ADR-005).
- Live cursors with name labels.
- In-progress strokes and drags as **ephemeral state** (`EphemeralStore`, not the board document).
- Auto-save to SQLite update log + periodic snapshot.
- Reconnect after brief drop with version-vector handshake.

**Export**
- PNG (current viewport).
- `.nibroom` file (reopenable, re-hostable).

**Platform**
- Released on Windows and Android, through GitHub Releases (`RELEASE.md`).
- One codebase. CI builds all five platforms, so problems on the others show up early.
- Responsive UI: desktop toolbar + mobile bottom bar.
- Touch gestures: two-finger pan, pinch zoom, long-press context.

### 3.2 Pen & Input Features

**Pressure & geometry**
- Pressure-sensitive stroke width (normalized pressure).
- Pressure curve customization (gamma, min/max width).
- Tilt-sensitive shading / calligraphy (tilt + orientation).
- Barrel rotation (for pens that expose it — some Wacom/S-Pen models).
- Velocity-based width fallback (for pens without pressure, e.g., mouse).
- Stroke stabilization / smoothing (moving average or one-euro filter).
- Path simplification on commit (RDP) to keep CRDT small.

**Pen ergonomics**
- **Pen-only mode**: ignore touch drawing while a pen is active — prevents accidental palm strokes. Two-finger pan and pinch zoom still work.
- Palm rejection state machine: OS palm rejection + app-level pen-only mode.
- Eraser on every device: the pen's eraser end where there is one (toggles while inverted), and always a UI button. On iPad, also double-tap or squeeze; on Android, also the S-Pen side button.
- Barrel button / side button shortcuts (configurable).
- Apple Pencil double-tap (switch tool) and squeeze (tool palette) — Stylet exposes these as `StylusActionEvent`.
- Hover preview: show brush size/position before touch-down (Apple Pencil hover, S-Pen hover).
- Predicted points for latency compensation — render predictions, never commit or send them. Android and iPad only.
- High-frequency sampling: request native 120 Hz / 240 Hz sample rates where the OS exposes them.
- Wacom / tablet support on desktop (pressure, eraser, barrel buttons).

**Tooling**
- Pen, marker, highlighter, brush presets (later: custom brushes).
- Laser pointer (ephemeral state only).
- Ruler / straight-line assist.
- Shape recognition ("draw a rough circle → perfect circle") — v0.3+.
- Handwriting-to-text (optional, on-device) — research.

### 3.3 Cross-Platform Features

| Feature | Desktop | Tablet / Mobile |
|---|---|---|
| Toolbar layout | Top/left floating toolbar | Bottom bar + collapsible palette |
| Pointer input | Mouse, trackpad, pen, Wacom | Touch, pen, external keyboard |
| Pan/zoom | Wheel + trackpad gestures | Two-finger pan, pinch zoom |
| File access | Native file picker, drag-drop, recent files | Share sheet, Files integration |
| System integration | System tray, menu bar, keyboard shortcuts | Backgrounding, orientation change |
| Keyboard | Full shortcut set | External keyboard shortcuts |
| Multi-window | Optional (v0.3) | N/A |
| Accessibility | Screen reader, keyboard nav, high contrast | Same + larger touch targets |

**Platform-specific behaviours:**
- **Windows:** `WM_POINTER` pen path via Stylet; MSIX installer; firewall guidance on first host.
- **macOS:** notarized DMG; Apple Pencil only relevant on iPad, but trackpad pressure and Wacom support matter.
- **Linux:** Wayland tablet protocol; AppImage + `.deb`; test on GNOME and KDE.
- **Android:** S-Pen via `MotionEvent`; `androidx.ink` fallback; back-gesture handling.
- **iOS/iPadOS:** `UIPencilInteraction` bridge; Files app integration.

### 3.4 Collaboration Features (beyond MVP)

**v0.2**
- Deferred from v0.1: diamond and triangle, lasso selection, rotating, snap-to-grid, tilt shading, SVG and JSON export, and avatars, status, and selection highlights of others.
- More platforms, one at a time. Each passes its own pen test first.
- Read-only viewer role.
- Host moderation: kick, lock board, mute chat.
- Comments / annotations on elements.
- Chat sidebar (optional, local-only).
- Board templates: retro columns, kanban, standup grid, dot-voting.
- Images: drag-drop, paste, file picker; content-addressed asset store.
- Full `.nibroom` file format with embedded assets.

**v0.3**
- **WebRTC mesh transport** alongside relay — no central point.
- Multiple boards per session (tabs).
- Follow mode / viewport sync.
- Laser pointer + screen pin.
- Voice chat (optional, WebRTC).
- Session recording / replay (from update log).

**v0.4+**
- AI assistant: summarize board, generate diagram from text, cluster sticky notes.
- Smart shape recognition.
- Handwriting recognition.
- Cloud sync (opt-in) for cross-network collaboration.
- Web client (Flutter Web) for joining from a browser.
- Plugin API for custom tools/shapes.

### 3.5 Security & Privacy

- **Opt-in visibility** — never advertise unless the user starts a session.
- **Host approval** — PIN alone is insufficient; every new member must be approved. Members rejoin with the board key, without a second approval.
- **Encrypted transport** — AES-GCM with new traffic keys per connection.
- **Join key exchange** — must resist offline PIN guessing by an attacker who has read the source: CPace, a PAKE, for PIN, QR, and rejoining (ADR-002). No public release without it.
- **No outbound internet calls** in MVP — verifiable by firewall test.
- **Kick/block** (v0.2) — replace the board key, PIN, and QR code; remaining members get the new key. Members who were offline must be approved again. **Limit:** a kicked member keeps the old key, so members who were offline during the kick trust a board that person hosts until they meet a host with the new key (ADR-003).
- **Dishonest host** — can show members different boards and lie about the comparison. Not noticed until someone else hosts. Known limitation of v0.1, described in `SECURITY.md` (ADR-006).
- **Borrowed peer id** — edits under an offline member's id are accepted, and noticed when that member returns (ADR-006).
- **Passive discovery only** — no port scanning, no ARP sweeps.
- **Data at rest** — plaintext by default; optional passphrase encryption in v0.2.
- **Audit log** (v0.3) — join/leave/kick events, local only.
- **Newer database** — refuse to open a database written by a newer app version, and change nothing. `sqflite` doesn't do this by itself (ADR-007).
- **Hostile elements can't block "Save a copy"** — it copies one element at a time, skips one that fails, and reports it.
- **Keep the last good snapshot** — always keep at least two verified snapshots, and never delete a good one in favor of a damaged one.

### 3.6 Persistence & Data

Decided in ADR-007; details in `docs/design/Q10-persistence.md`.

- SQLite schema, with `board_id` as the key: `boards(board_id, title, board_key, key_id, opened_at, opening, last_seq)`, `updates(board_id, seq, part, ops, data)`, `snapshots(board_id, number, part, upto, data)`. `assets(board_id, hash)` is added with images in v0.2.
- Update and snapshot data are Loro exports ("all updates"), in rows of at most 512 KB.
- **Update numbers** (`seq`) count per board without gaps. `ops` records which Loro edits a row holds.
- **Peer id:** a fresh Loro peer id every time a board opens. Never save or reuse one.
- **Compaction:** merge updates into a snapshot when they exceed 1 MB or a quarter of the last snapshot, whichever is larger. Stop at the first missing or damaged update, and continue after a sync has brought its edits.
- **Snapshots:** each device makes its own and keeps the newest two verified ones. Loading uses the newest one that works, then the updates after it.
- **Undo** doesn't survive closing the app (v0.1 limitation).
- **Deleted elements and edit history** stay in the board and in `.nibroom` files. Cleaning them up (tombstone GC) comes in v0.2.
- **Size limits (provisional, by bytes with history):** warn at 50 MB with a "Save a copy" button; add no new elements at 100 MB; stop syncing at 200 MB with the message "This board is too large to sync on this device". Revisit after testing phones: memory is several times larger. A 53 MB board took 333 MB after opening and 633 MB after reading every element, measured on a desktop (ADR-007).
- **"Save a copy"** contains only what is visible: no history and no deleted elements. It gets a new `boardId` and a new board key, so everyone must join it again. It must be easy to find, not hidden in settings.
- **Images (v0.2):** files named by SHA-256, stored once per device, and downloaded when the element appears.
- The board key lives in the app's private database, never in a `.nibroom` file (ADR-002).
- Export formats: PNG and `.nibroom` in v0.1; SVG and JSON in v0.2. `.nibroom` is a zip of `boardId`, Loro document state, and assets.
- Import: `.nibroom` in v0.1; JSON, and PNG/SVG as images, in v0.2. A JSON import gets a new `boardId`; otherwise, merging would duplicate its elements.
- Optional version history from update log (v0.3).

### 3.7 Performance & Scalability

- **Viewport culling** — render only elements intersecting the viewport.
- **Stroke simplification** — RDP or Visvalingam on commit.
- **Incremental sync** — version-vector diff, never full state after first connect.
- **Large operations must not delay small edits** beyond 0.2 s. Target, not yet reached: while 40 MB were added, others' edits took up to 4.1 s in the Q4 spike (ADR-006).
- **Snapshot compaction** — merges the update log. History still grows (Section 3.6).
- **GPU rendering** — Impeller; custom fragment shaders for brush effects later.
- **Background asset transfer** — images over the same WS channel, deduped by SHA-256.
- **Benchmarks**: 10k elements, 60 FPS pan/zoom on mid-tier hardware; 1k concurrent strokes.

### 3.8 Extensibility (future)

- Plugin API for custom shapes, tools, and export formats.
- Embed API: embed a Nibroom session in another app (e.g., a note-taking app).
- CLI companion: host a board from a terminal, useful for classrooms/workshops.
- REST/WebSocket API for external control (e.g., scripted board creation).

---

## 4. SDLC Plan

### 4.1 Phases and Gates

| Phase | Goal | Key deliverables | Gate |
|---|---|---|---|
| **0. Discovery** (1 week) | Validate stack assumptions | ADR-001 stack decision; pen-input spike on Windows with a simulated pen; WS/CRDT loopback proof (done). mDNS moved to the first item of Phase 1 | Spike demo: two windows sync a stroke and a sticky note (done, `spike/demo`); CRDT library decided (done: Loro, ADR-004). Windows simulated pen spike passes (done); real-hardware verification on the platforms being released is a Phase 2 exit requirement (ADR-001) |
| **1. Foundation** (1–2 weeks) | Project skeleton, CI, core sync | Flutter monorepo; CI matrix; discovery + pairing + WS relay, including the messages for cursors and strokes in progress; Loro sync; SQLite persistence; CI for the `loro_crdt` fork on five platforms. **First item:** a real Windows ↔ Android test on a local network without internet, with no mocks. Plan: `docs/design/Phase-1-plan.md` | Two real devices sync a stroke and a sticky note, found by mDNS. Automated test: host + 2 clients converge after random edits |
| **2. Canvas & pen** (2–3 weeks) | Drawing core with stylus fidelity | `CustomPaint` canvas; Stylet integration; pressure/tilt/palm rejection; shapes, text, sticky notes, stroke eraser; a color per tool; others' strokes visible while they are drawn | Real-hardware pen verification on the platforms being released, including pressure, Bluetooth delay, and palm rejection (exit requirement, ADR-001). For v0.1: Windows (Surface Pen or Wacom, if available) and Android (S Pen). Say so openly if a platform's pen isn't available. Each later platform tests its own pen before its release. Latency: 95% of stroke-starts show their first ink within 3 frames + 5 ms of pen-down (30 ms at 120 Hz, 55 ms at 60 Hz), over at least 200 stroke-starts on the device's own screen |
| **3. Collaboration** (2 weeks) | Multi-user presence and changing hosts | Presence list; live cursors with a color per person; undo/redo; QR scanning; **Host this board** | Fault-injection test: partition + heal → identical final state |
| **4. Platform hardening** (2 weeks) | Windows and Android behave; all 5 platforms build | Installers; firewall/mDNS UX; responsive layouts; keyboard shortcuts; share sheet | Platform matrix smoke test on real devices |
| **5. Polish & release** (1–2 weeks) | Export, accessibility | PNG; `.nibroom`; accessibility audit; contribution docs (Section 5) | Release candidate; user testing with 3–5 people on real LAN |
| **6. Scale** (ongoing) | Resilience and performance | WebRTC mesh; benchmarks | 10k-element board at 60 FPS; host migration under load |

### 4.2 Artifacts to Maintain

- **PRD** (this document + feature backlog).
- **ADRs**: `ADR-001-stack.md` (Flutter + Stylet via our fork, pen gates; consequences include dependency license compatibility), `ADR-002-board-identity-and-keys.md` (CPace, board key), `ADR-003-host-migration.md` (tap to host, split-brain rules), `ADR-004-crdt.md` (Loro, via our fork), `ADR-005-element-model.md` (element map + z-order list, tombstone delete), `ADR-006-transport.md` (WebSocket, message types, limits, discovery fallbacks; WebRTC mesh later). Numbers follow the topics, so ADR-006 was accepted after ADR-007, `ADR-007-persistence.md` (SQLite update log + verified snapshots, size limits).
- **Test plan**: convergence property tests, pen fidelity matrix, platform smoke matrix, security tests (wrong PIN, replay, tamper).
- **Protocol spec**: join handshake, version-vector exchange, ephemeral state message schema, asset transfer.
- **Threat model** (`docs/threat-model.md`): assumes public code and a readable protocol. Covers LAN attacker, rogue peer, malicious client, supply chain, data-at-rest, denied firewall.

### 4.3 Testing Strategy

| Layer | What | How |
|---|---|---|
| Unit | CRDT document ops, stroke simplification, pressure curve | Dart `test` |
| Property | Convergence: random edit sequences on N docs → identical final state | `fast_check` / custom generator |
| Integration | Discovery → join → sync → reconnect | Multi-instance harness on loopback |
| Network fault | Partition, latency, loss | `toxiproxy` / `tc netem` |
| Pen | Pressure, tilt, hover, palm rejection, predictions | Manual matrix + captured event fixtures |
| Platform | Build, launch, basic draw, join | CI matrix + real-device smoke |
| Security | Wrong PIN, replay, damaged updates, tampered ciphertext, unauthorized join | Scripted client |

### 4.4 CI/CD

- GitHub Actions matrix: Windows, macOS, Ubuntu, Android, iOS (macOS runner). All five build; v0.1 releases only Windows and Android.
- Lint + format + unit + property tests on every PR.
- Platform builds on `main`; signed installers on tag.
- Public-repo rules for secrets, PR triggers, and signing: Section 5.
- Pen-input fixture tests run on self-hosted tablet runners if available, on maintainer-approved branches only and never on fork PRs; otherwise manual gate.
- Benchmark job: convergence time + element count thresholds.

### 4.5 Agent Skills

The coding agent supports **Skills** as `.agents/skills/<name>/SKILL.md` with YAML frontmatter — reusable institutional knowledge and workflows. Put skills **in the repo** so they version with the code.

**Skills to create:**

| Skill | Purpose |
|---|---|
| `nibroom-architecture` | Stack constraints, ADR index, "don't use X because Y" rules |
| `nibroom-crdt` | Loro patterns: ephemeral state vs committed updates, undo scope, snapshot policy |
| `nibroom-pen` | Stylet integration: event → StrokeBuilder → ephemeral state → commit; palm rejection state machine |
| `nibroom-networking` | mDNS TXT schema, join handshake, WS message types, reconnect version-vector flow |
| `nibroom-testing` | Convergence property tests, fault-injection harness, platform smoke checklist |
| `nibroom-security` | Session key derivation, approval gate, no-internet invariant, kick/block rules |
| `verify` | End-to-end self-verification: build, run two clients, assert sync, run pen fixture tests |

**Reference skill collections to adapt:**
- Public skill collections covering product, architecture, testing, and release roles.
- `sdlc-ai-workflow` — 26 agents across 6 SDLC phases with quality gates.

---

## 5. Open-Source Governance

Nibroom is open source under **Apache-2.0** and developed on GitHub. Business model, governance, and contribution terms are deferred (Q9 in the Discussion Guide).

- **Public reasoning trail:** the Discussion Guide, ADRs, and `.agents/skills/` are committed to the public repo.
- **Dependency licenses:** every dependency needs a verified, compatible license, recorded in ADR-001 before Phase 1. An incompatible license is a decision point in ADR-001.
- **CI/CD on public runners:** no secrets in the repo or in PR workflows; no `pull_request_target` running PR code; signing via OIDC or maintainer-held keys; signed releases on tag.
- **Public from day 1. Required before first push:** `LICENSE` (Apache-2.0) and `SECURITY.md` (a stub is enough; the full text comes before the first release).
- **Contribution docs, Phase 5, required before public launch:** `README.md`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `CHANGELOG.md`, `.github/ISSUE_TEMPLATE/`, `.github/PULL_REQUEST_TEMPLATE.md`.
- **Security:** the design assumes attackers have the source. The threat model lives in `docs/threat-model.md`, and `SECURITY.md` links to it.

---

## Appendix A — Background & Decision History

This appendix preserves the reasoning trail so future contributors and AI agents understand *why* the product and stack look the way they do, not just *what* they are.

### A.1 The original idea space

Seventeen LAN-native app ideas were generated and grouped into four themes:

**Social & communication:**
1. LAN Lounge — local-only chat + presence
2. Offline Mesh Messenger — store-and-forward across LAN peers
3. Local Collaborative Whiteboard / Notes

**Sharing & collaboration:**
4. LocalDrop — AirDrop-style file sharing
5. LAN Sync Folder — Dropbox-like sync between LAN machines
6. Local Media Jukebox — shared playlist with voting
7. LAN Clipboard & Handoff
8. Classroom / Workshop Controller

**Utilities & security:**
9. Device & People Map — consented LAN inventory
10. Network Health Dashboard
11. Small-Office Asset Tracker
12. IoT Neighborhood Watch
13. Local Backup Mesh
14. "Who's Hogging Bandwidth?" Monitor

**Fun & social:**
15. LAN Party Hub — game lobby and server browser
16. Proximity Bulletin Board
17. Local Multiplayer Turn-Based Game Platform

### A.2 Shortlist and why the whiteboard won

**LocalDrop** and **LAN Lounge** were the initial favorites for fastest MVP. The whiteboard was chosen instead because:

- **Richer demo** — a live multi-user canvas is a more compelling story than file transfer.
- **CRDT is the hard part**, and Loro solves it well — the risk is contained.
- **Pen input is a real differentiator** on tablets, and it maps cleanly to a "local, no-cloud" pitch.
- **LAN-native social layer** (presence, avatars, cursors) is genuinely hard for cloud whiteboards to replicate.
- **Natural upgrade path** to templates, voice, and host migration without changing the core.

### A.3 Why the stack pivoted from Tauri to Flutter

The initial design used **Tauri 2 + Rust backend + Excalidraw/Konva + Yjs (JS)**. The pivot was driven by one requirement: **cross-platform pen input on five platforms**.

| Original (Tauri plan) | Updated (Flutter plan) | Why |
|---|---|---|
| Tauri 2 + Rust backend | **Flutter + Dart backend (Rust later)** | Tauri mobile pen latency is a known risk; Flutter covers 5 platforms with one UI layer |
| Excalidraw / Konva | **Custom `CustomPaint` canvas** | Excalidraw pen experience is weak on tablets; tldraw has better pen but commercial license + no maintained Yjs binding |
| Yjs (JS) | **Loro 1.21.3, through a fork of `loro_crdt`** | The plan was `yjs_dart`, then `yrs-dart`. The Q1 spike ruled out both, and `dart_crdt` too; Loro passed every blocker test (ADR-004) |
| WebSocket relay in Rust | **Dart WebSocket + mDNS** | Fewer moving parts for MVP; Rust networking can return with FFI if needed |
| Desktop only | **Windows, macOS, Linux, Android, iOS** | Flutter covers all five from one codebase |
| No pen-specific features | **Full pen feature set** | Stylet covers pressure, tilt, rotation, Apple Pencil gestures, predictions, device IDs across all platforms |

### A.4 Trade-offs we accepted

- **Loro is a Rust library behind a small fork.** Contributors need Rust, and boards are saved in Loro's own format. The way out is an export to neutral JSON, which is tested.
- **Flutter desktop** is less mature than Electron/Tauri for some system integration. Mitigated by testing the platform matrix early and pinning Flutter versions.
- **Custom canvas** means we own the rendering layer. Mitigated by using `CustomPaint` with viewport culling and keeping the element model simple.
- **No internet in MVP** limits reach but is the product's identity. Opt-in cloud sync is a v0.4+ feature.

---

## Appendix B — Glossary

| Term | Definition |
|---|---|
| **ADR** | Architecture Decision Record — a short document capturing a decision, its context, and consequences. |
| **Ephemeral state** | Short-lived state per member: cursors, presence, and strokes in progress. Not saved in the board. In code: Loro's `EphemeralStore`. |
| **CRDT** | Conflict-free Replicated Data Type — data structure that merges concurrent edits deterministically. |
| **Host** | The machine that advertises the session and runs the relay/persistence. |
| **mDNS** | Multicast DNS — zero-configuration discovery on the local network (Bonjour, Avahi). |
| **Palm rejection** | Ignoring touch input while a pen is active so the user's hand doesn't draw. |
| **Pen-only mode** | App-level policy that ignores touch drawing while a pen is active. Two-finger pan and pinch zoom still work. |
| **RDP** | Ramer–Douglas–Peucker — polyline simplification algorithm used to shrink committed strokes. |
| **Version vector** | Loro's summary of which updates a member has seen; used to send only the difference on reconnect. Yjs and older Nibroom documents call it a state vector. |
| **Stylet** | Flutter package providing cross-platform stylus input (pressure, tilt, rotation, gestures, predictions). |
| **LoroDoc** | A Loro document, which holds the board's shared data. |
| **LoroText** | Loro's shared text type, for several people typing in the same text. |
| **UndoManager** | Loro's undo and redo. It records only this member's own edits. |

---

## Appendix C — References & Prior Art

### C.1 Frameworks & libraries

- **Flutter** — cross-platform UI toolkit (flutter.dev)
- **Stylet** — cross-platform stylus input for Flutter (pressure, tilt, rotation, Apple Pencil gestures, predictions)
- **Loro** — CRDT library with a Rust core, used through our fork of `loro_crdt` (ADR-004)
- **sqflite** — SQLite plugin for Flutter (Android, iOS, macOS)
- **sqflite_common_ffi** — FFI-based sqflite implementation, used on Windows and Linux
- **cryptography** — Dart package for AES-GCM, HKDF, and other primitives
- **bonsoir** — mDNS/Bonjour advertising and browsing on all five platforms
- **web_socket_channel** — Dart WebSocket client/server

### C.2 Prior art & inspiration

- **Excalidraw** — open-source whiteboard (MIT); strong desktop UX, weaker tablet pen experience
- **tldraw** — polished whiteboard; commercial license; good pen support; no maintained Yjs binding
- **Microsoft Whiteboard** — reference for pen-first UX on Windows and Surface
- **Apple Freeform** — reference for Apple Pencil gestures and iPad collaboration UX
- **Samsung Notes** — reference for S-Pen ergonomics
- **drafft.ink** — Rust + WebGPU pen-first whiteboard; useful reference for low-latency ink

### C.3 Agent skills & SDLC references

- Public skill collections covering product, architecture, testing, and release roles
- `sdlc-ai-workflow` — 26 agents across 6 phases with quality gates

### C.4 Document control

| Version | Date | Change |
|---|---|---|
| 1.0 | 2025 | Initial approved specification: stack decision, feature catalog, SDLC plan, agent prompt, background appendix. |

---

*Nibroom Spec v1.0 — end of document.*