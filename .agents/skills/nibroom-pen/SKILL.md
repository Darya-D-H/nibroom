---
name: nibroom-pen
description: Pen input rules for Nibroom - Stylet, latency, prediction, eraser, palm rejection, and drawing ink. Apply when touching pen, touch, or eraser input, stroke building, or canvas rendering, and when upgrading Flutter or Stylet.
---

# nibroom-pen

## When to use
- Changing pen, touch, or eraser input
- Building, drawing, simplifying, or saving a stroke
- Changing how the canvas draws finished elements
- Upgrading Flutter or Stylet

**What is tested:** Windows with a simulated pen, on one computer with a 144 Hz screen. Everything about Android, iPad, macOS, and Linux below is read from source code or documentation, and has never been run. Real pens are a Phase 2 exit requirement (ADR-001).

## Rules

**Input**
- The path is: OS event, Stylet, `PenInputController`, `StrokeBuilder`, `EphemeralStore` while drawing, one Loro commit on pointer-up.
- Use Stylet through our fork, tag `v0.1.4+nibroom.1`: 0.1.4 plus three fixes and nothing else. Keep the original authors' credit. The Windows fix took native points from 0 of 40 to 40 of 40. The two iPad fixes have never been compiled by us.
- **Draw from `Stylet.instance.nativeMotions`, not `StyletListener`.** `StyletListener` gives one point per Flutter event. With Dart blocked 45 ms at a time, Flutter's events kept about 1,550 of 4,800 points and the native stream kept all. It can also be one point behind, which gives the wrong pressure.
- Keep every point at the pen's own rate. Draw once per frame.

**Silent fallback**
- Without native data, Stylet falls back to Flutter's events and says nothing. **Warn when 4 Flutter pen events pass without a native point.** Then log it and draw from Flutter's events for the rest of the stroke. Do not silently degrade.
- A stroke that ends without any native point counts too, because a tap has fewer than 4 events.
- Check from the first hover or touch. Nothing arrives at app start.

**Latency**
- Target: 95% of stroke-starts show their first ink within 3 frames + 5 ms of pen-down. That is 26 ms at 144 Hz, 30 at 120 Hz, and 55 at 60 Hz.
- The target is a limit, not a measurement. Results are under Patterns.

**Prediction**
- Predicted points never leave the device: not saved, not committed to Loro, and not sent through `EphemeralStore`. Only real points of a stroke in progress go there.
- Draw one predicted tail, at most 2 frames long. Each new real point replaces the whole tail. It disappears on pen-up.
- A corrected pressure or angle applies only while the stroke is in progress.

| | Prediction |
|---|---|
| Android | Through Stylet (AndroidX). Not run |
| iPad | Through Stylet (Apple's predicted touches). Not run. PencilKit is a separate drawing engine, not a source of points for our canvas |
| Windows | **None. v0.1 limitation.** 144 Hz measured well; 60 Hz will feel slow |
| macOS, Linux | None in Stylet's source. Not run |

**Eraser**

| | Control |
|---|---|
| Windows | Eraser end (Surface Pen), or the UI button |
| macOS, Linux | Eraser end (Wacom), or the UI button |
| Android | S Pen side button switches to the eraser. The UI button is always there |
| iPad | UI button, plus double-tap (Pencil 2) or squeeze (Pencil Pro). No Apple Pencil has an eraser end |

- On Windows, Flutter's own events mark only an inverted pen as an eraser. A pen with an eraser button that isn't inverted arrives as a normal pen with the second button pressed, so the fallback must check both.

**Palm rejection**
- Stylet has none. Use the system's, plus our pen-only mode.
- Pen-only mode ignores touch **drawing**. Two-finger pan and pinch zoom still work.
- A palm often lands before the pen. When the pen touches, throw away what fingers have started to draw.

**Drawing ink**
- **Never redraw finished strokes in every frame.** Keep them as an image. With 500 strokes, first ink took 96 ms when redrawn and about 10 ms as an image (medians). A `RepaintBoundary` alone didn't prevent it.
- The image is a cache. All stroke points stay in Loro, which is what syncs and is saved.
- Redraw it when a finished element changes: color, move, delete, undo, or an edit from someone else.
- Pan and zoom need it redrawn, or a cache that knows the zoom level. **Phase 1 design task.**
- Keep the settled part of a very long stroke as an image too.

**Stroke shape**
- Store tilt with the stroke. Shading with it comes in v0.2.
- Pressure is normalized to 0 to 1. The curve has a gamma, a minimum width, and a maximum width, all adjustable. The spike used 0.6 and 1 to 6 pixels, which are placeholders until someone tries a real pen.
- Simplify with Ramer-Douglas-Peucker when the stroke is committed, to keep the CRDT small. Never while drawing. Count the width as well as the position. The spike used a tolerance of 0.3 pixels.
- Don't use recursion for it: a long stroke could overflow the stack.

## Patterns

### Spike results
`spike/pen`, measured with a simulated pen at 144 Hz, 200 stroke-starts per run. A simulated pen skips the digitizer and its driver, which the target doesn't count either.

| Pen-down to ink | Median | 95% | Worst |
|---|---|---|---|
| Spike's last run, empty board | 9.7 ms | 14.9 ms | 17.3 ms |
| Spike's last run, 500 strokes | 9.5 ms | 14.2 ms | 17.9 ms |
| Clean baseline, empty board | 10.8 ms | 15.1 ms | 19.0 ms |
| Clean baseline, 500 strokes | 10.4 ms | 15.9 ms | 21.6 ms |
| Calculated beforehand | 19 ms | | 23 ms |

The worst stroke in the spike's runs took 20.8 ms, in the first run. A later run while a full-screen game was using the computer gave 10.6 ms, 16.3 ms, and 34.8 ms on an empty board. At 60 Hz nothing was measured: the formula gives 52 ms at worst, and scaling the measured results gives about 35 ms for 95%.

### Code to start from
- `spike/pen/lib/stroke.dart`: `StrokeBuilder`, `InkImage`, pressure curve, `simplify`
- `spike/pen/lib/pen_input.dart`: `PenStroke` and `NativeWatch` (fallback), `PenOnly` (palms)

### Simulated pen
**Simulated pen input is not sandboxed to the app.** Windows sends it to whatever is under that point. In the first runs, a wrong offset drew over another program. Before the pen touches anything, check that it hovers over our own window, and stop if it doesn't. See `spike/pen/lib/fake_pen.dart`.

## Anti-patterns
- Detecting fallback by "pressure and tilt are always 0". Flutter still sends pressure in a real fallback, so it never fires. It does fire for a hovering pen.
- Calling latency good because an empty board is fast.
- Hand-written platform code for pen input while Stylet works on that platform.
- Turning on Stylet's Windows prediction. It is experimental and needs extra Microsoft packages.

## Decisions that affect this
- ADR-001: Application stack. Accepted for Phase 0; real pens must pass before Phase 2 ends.
- ADR-005: Canvas element model, with a note on rendering.
- Spec 2.1, 3.2, and 4.1. Details: `docs/design/Q2-Q8-pen.md`.

## Open questions
- The ink cache with pan and zoom (Phase 1)
- Windows prediction in v0.2 or later: our own guesses, which can snap back visibly when wrong, or a different pen library
- Stylet's C++ tests have never been run; run them before proposing the fork's changes upstream
- Real pens, pressure, Bluetooth, palms, and 60 and 120 Hz screens (Phase 2, for the platforms being released). For v0.1: S Pen on a Galaxy Tab S9, and a Surface Pen or Wacom on Windows if one is available. If not, say so in the release notes
