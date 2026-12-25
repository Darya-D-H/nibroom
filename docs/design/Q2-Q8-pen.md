# Q2 and Q8: Pen latency and Stylet

**Status:** Draft. The spike has not run.
**Covers:** spec §2.1 (R2 to R5), §2.6, and the Phase 2 gate in §4.1.
**Security:** pen input stays on the device, so there is nothing to encrypt or authenticate here. Strokes from other people are covered by [Q5](Q5-element-model.md).

**Nothing in this document was measured by us.** Every number has a label: "calculated" (from the formula in [A](#a-what-30-ms-means)), "estimated" (my judgment, no measurement), or "reported" (someone else's figure, linked). "Read in the source" means Flutter 3.50.4 or Stylet 0.1.4, checked on 2026-12-26.

## Answers

| Question | Answer |
|---|---|
| What does 30 ms measure? | From the system's timestamp on the pen-down event to the first frame that shows ink. The first ink is a dot, so it doesn't wait for a second point |
| Is 30 ms realistic? | At 120 Hz, yes, with about 3 ms to spare (calculated). **At 60 Hz, no**: the worst case is about 52 ms, on every platform |
| Proposed target | 95% of strokes within **3 frames + 5 ms**. That is 30 ms at 120 Hz and 55 ms at 60 Hz |
| Where is the time lost? | Waiting for frames. Stylet, Dart, and our own code are about 2 ms of it (estimated) |
| Prediction? | Yes, on Android and iPad, where the system provides it. It hides lag while the pen moves, but doesn't change the pen-down number |
| Bluetooth? | Outside the 30 ms. The Pencil's position doesn't wait for it; pressure may be corrected a moment later |
| Does Stylet work today? | Version 0.1.4 is reported broken on **Windows and iPad**. The other three look right in the source, but I found no test on a real device |
| Keep Stylet? | Yes, but pinned to a small fork with the three waiting fixes. Flutter's own pen events are the fallback, plus a small bridge where they fall short |

## A. What 30 ms means

### Two numbers, not one

| | Starts | Ends | Used for |
|---|---|---|---|
| **Pen-down** | System timestamp of the pen-down event | First frame presented with ink from it | The Phase 2 gate |
| **While drawing** | System timestamp of each point | First frame presented with that point | Checked too, same limit |

Report the median and the 95th percentile over at least 200 strokes, never the average alone.

**Outside the number, but felt by the user:**

| Extra | Size |
|---|---|
| Digitizer: contact until the system has the event | Up to one sample: 4.2 ms at 240 Hz, 7.5 ms at 133 Hz (calculated), plus an unknown hardware delay |
| Screen: from the frame being presented to light at the pen tip | About half a frame: 4 ms at 120 Hz, 8 ms at 60 Hz (estimated) |
| Prediction | Subtracts up to about one or two frames while moving (estimated) |

Vendor figures such as Apple's [9 ms](https://9to5mac.com/2019/06/06/pencilkit-apple-wwdc/) come from the vendor's own drawing engine, with prediction. They can't be compared with ours.

### The formula

With `T` as the time of one frame (16.7 ms at 60 Hz, 8.3 ms at 120 Hz):

`2 ms of code + wait for the next frame (0 to T) + build and draw (T) + system compositor (T)`

- **Build and draw** counts as a whole frame, because the result is shown at the next refresh however fast we are. If it takes longer than `T`, add another frame.
- **Compositor** is an estimate, and the weakest one here. It is zero in the best case, such as a full-screen window that skips the compositor.

| Screen | Typical | Worst without a missed frame | Typical, no compositor frame | Target: 3T + 5 |
|---|---|---|---|---|
| 60 Hz | 44 ms | 52 ms | 27 ms | **55 ms** |
| 90 Hz | 30 ms | 35 ms | 19 ms | **38 ms** |
| 120 Hz | 23 ms | 27 ms | 15 ms | **30 ms** |
| 144 Hz | 19 ms | 23 ms | 12 ms | **26 ms** |

All calculated. One missed frame at 120 Hz costs 8.3 ms and breaks the target.

30 ms is not "2 frames at 60 Hz" in practice, because a pen event can arrive just after a frame has started.

### Sample rates

| Pen | Rate | Source |
|---|---|---|
| Apple Pencil | Up to 240 Hz, delivered in groups at about 60 Hz unless the app asks for the rest | [Apple](https://developer.apple.com/documentation/uikit/getting-high-fidelity-input-with-coalesced-touches) |
| Windows pens | At least 133 Hz to be certified. I found no Microsoft figure for Surface pens, so "120 Hz" is unconfirmed | [Microsoft](https://learn.microsoft.com/en-us/windows-hardware/design/component-guidelines/moving-jitter) |
| Wacom Intuos Pro | 200 Hz (2017 model); 300 Hz reported for 2025 | [Wacom](https://developer-support.wacom.com/hc/en-us/articles/9354492149527-Wacom-Device-Specifications), [CG Channel](https://www.cgchannel.com/2025/02/wacom-launches-redesigned-intuos-pro-pen-tablets) |
| S Pen | "240 Hz" is unconfirmed: no Samsung figure found | |

**Rule:** keep every point at the pen's own rate and draw once per frame. No cap. A higher rate gives a smoother line, but improves latency by only a few milliseconds. The line is simplified when the stroke is saved, not while drawing.

## B. Budget per platform

Stages 3 to 7 add up to the target; stages 1, 2, and 8 are outside it. Times are in milliseconds. Unless marked, code stages are **estimated** and frame stages **calculated**.

| Stage | Budget |
|---|---|
| 1. Pen and digitizer | Outside the target |
| 2. System driver, until the event has a timestamp | Outside the target |
| 3. System to our app, and Stylet's native code | 1 |
| 4. Dart: `StyletListener`, `PenInputController`, `StrokeBuilder` | 1 |
| 5. Wait for the next frame | 0 to T |
| 6. `CustomPaint` and GPU | T: at 120 Hz, at most 3 for Dart, 4 for the GPU |
| 7. Compositor | T |
| 8. Screen | Outside the target |

The table is the same for every platform. What differs:

### Windows (Surface at 120 Hz, Wacom on any screen)

| Stage | 120 Hz | 60 Hz | Note |
|---|---|---|---|
| 1. Pen | up to 7.5 | up to 7.5 | Calculated from 133 Hz |
| 3. System and Stylet | 1 | 1 | `WM_POINTER` message |
| 4. Dart | 1 | 1 | |
| 5. Wait | 0 to 8.3 | 0 to 16.7 | |
| 6. Draw | 8.3 | 16.7 | |
| 7. Compositor | 8.3 | 16.7 | Estimated; may be 0 in full screen |
| **Worst** | **27** | **52** | |

- **Biggest risk:** Flutter runs Dart on the thread that reads window messages (read in the source). While Dart is busy, pen messages wait, Windows merges them, and Flutter passes on only the last point. In a [synthetic test](https://github.com/flutter/flutter/issues/198864), 120 points became 32 (reported; [fix](https://github.com/flutter/flutter/pull/198865) still open).
- **Optimize:** read `GetPointerPenInfoHistory` to get the lost points back; keep Dart work under 3 ms per frame.

### Android (Galaxy Tab at 120 Hz)

| Stage | 120 Hz | 60 Hz | Note |
|---|---|---|---|
| 1. Pen | about 4 | about 4 | Estimated; the S Pen's rate is unconfirmed |
| 3. System and Stylet | 1 | 1 | Flutter already asks for events without waiting for a frame (`requestUnbufferedDispatch`, read in the source) |
| 4. Dart | 1 | 1 | |
| 5. Wait | 0 to 8.3 | 0 to 16.7 | |
| 6. Draw | 8.3 | 16.7 | |
| 7. Compositor | 8.3 | 16.7 | Estimated |
| **Worst** | **27** | **52** | |

- **Biggest risk:** drawing. One team building a handwriting app [reports](https://github.com/flutter/flutter/issues/198864) that pure Flutter felt slow with many strokes on the page, and moved the stroke in progress to a native layer. Flutter also drops grouped points here ([open fix](https://github.com/flutter/flutter/pull/196868)).
- **Optimize:** cache finished strokes so a frame redraws only the current one; use Android's prediction. **Last resort:** Android's [front-buffer drawing](https://developer.android.com/develop/ui/views/touch-and-input/stylus-input/advanced-stylus-features), which skips stages 5 to 7 but needs a native view over the canvas.

### iPad (Pencil at 120 Hz on iPad Pro; many other iPads are 60 Hz)

| Stage | 120 Hz | 60 Hz | Note |
|---|---|---|---|
| 1. Pencil | up to 4.2 | up to 4.2 | Calculated from 240 Hz |
| 3. System and Stylet | 1 | 1 | |
| 4. Dart | 1 | 1 | |
| 5. Wait | 0 to 8.3 | 0 to 16.7 | iPadOS holds touches until the next refresh, so this wait happens before our app sees them |
| 6. Draw | 8.3 | 16.7 | |
| 7. Compositor | 8.3 | 16.7 | Estimated from the one frame that Flutter still loses against native apps ([open work](https://github.com/flutter/flutter/pull/191388)) |
| **Worst** | **27** | **52** | |

- **Biggest risk:** the Flutter version. A change that saves [one frame of touch delay](https://github.com/flutter/flutter/pull/191444) is in 3.50.4 but not in 3.47.9. On 3.47.9, add one frame: 35 ms at 120 Hz, which misses the target.
- **Optimize:** use Apple's predicted touches. **PencilKit isn't a faster way to feed our canvas.** It brings its own canvas and stroke format, so using it means a second drawing engine.
- **Bluetooth:** Apple [says](https://developer.apple.com/documentation/uikit/handling-input-from-apple-pencil) that pressure and angle can arrive late, so it first sends estimates and then corrections. Position isn't on that list. Corrections change the line's width, not where it is.

### macOS (Wacom, usually a 60 Hz screen)

| Stage | 120 Hz | 60 Hz | Note |
|---|---|---|---|
| 1. Pen | up to 5 | up to 5 | Calculated from 200 Hz |
| 3. System and Stylet | 1 | 1 | Wacom's driver time is unknown |
| 4. Dart | 1 | 1 | |
| 5. Wait | 0 to 8.3 | 0 to 16.7 | |
| 6. Draw | 8.3 | 16.7 | |
| 7. Compositor | 8.3 | 16.7 | Estimated |
| **Worst** | **27** | **52** | |

- **Biggest risk:** no pen data without a plugin. Flutter reports a Wacom pen as a **mouse** with no pressure (read in the source; [request open since 2024](https://github.com/flutter/flutter/issues/146387)).
- **Optimize:** turn off mouse event merging, which Stylet does.

### Linux (Wacom on Wayland, usually a 60 Hz screen)

| Stage | 120 Hz | 60 Hz | Note |
|---|---|---|---|
| 1. Pen | up to 5 | up to 5 | Calculated from 200 Hz |
| 3. System and Stylet | 1 | 1 | |
| 4. Dart | 1 | 1 | |
| 5. Wait | 0 to 8.3 | 0 to 16.7 | |
| 6. Draw | 8.3 | 16.7 | |
| 7. Compositor | 8.3 | 16.7 | Estimated; differs per desktop environment |
| **Worst** | **27** | **52** | |

- **Biggest risk:** Flutter changes. 3.50.0 to 3.50.2 made pens very slow; the reporter [says 3.50.3 fixed it](https://github.com/flutter/flutter/issues/196705).
- **Optimize:** pin Flutter and repeat the pen check at every upgrade.

**Version:** 3.50.4 has both the iPad improvement and the Linux fix, so it is the version to pin.

## C. Prediction

| Platform | Source |
|---|---|
| iPad | Apple's predicted touches, through Stylet |
| Android | AndroidX motion prediction, through Stylet |
| Windows | None by default. Stylet has an experimental option; leave it off |
| macOS, Linux | None |

We don't write our own predictor in v0.1. If Windows, macOS, or Linux feel slow on real hardware, that is the time to reconsider.

**Rules:**

1. A stroke is the real points plus **one** predicted tail. Every new real point throws the whole tail away and replaces it. Tails never add up.
2. The tail is drawn separately. It is never simplified, never sent to other people, and never saved.
3. The tail reaches at most 2 frames ahead. Anything longer is cut.
4. On pen-up or cancel, the tail disappears in the same frame.
5. A correction replaces the pressure and angle of a point that is still in the current stroke. After the stroke is saved, corrections are ignored.

The visible jump is therefore never larger than one tail's error. How large that is on a real pen can only be seen on a device.

## D. What Flutter delivers without Stylet

This matters because it is the cheapest fallback. Read in the source of 3.50.4.

| | Windows | Android | iPad | macOS | Linux |
|---|---|---|---|---|---|
| Pressure | Yes | Yes | Yes | **No** | Yes |
| Tilt | **No** | Yes | Yes | **No** | **No** |
| Hover | Yes | Yes | As a mouse, without height or angle ([issue](https://github.com/flutter/flutter/issues/195249)) | As a mouse | Yes |
| Barrel rotation | Yes | **No** | **No** | **No** | Yes |
| Eraser end | Yes, see below | Yes | The Pencil has none | **No** | Yes |
| Every point | **No** | **No** | **No** | Not checked | Not checked |

**Windows eraser:** Flutter calls the pen an eraser only when Windows says it is inverted. Microsoft [requires](https://learn.microsoft.com/en-us/windows-hardware/design/component-guidelines/windows-pen-states) that flag for pens with an eraser end, but not for pens with an eraser button. Those arrive as a normal pen with the second button pressed, so our code must check both.

## E. Stylet today

| | |
|---|---|
| Version | 0.1.4, 2026-10-08. No commits since |
| Author | One person. MIT license |
| Issues | None open or closed, which more likely means few users than no bugs: 261 downloads in 30 days |
| Pull requests | 3 open, from two outside developers, none with a reply. The oldest is from 2026-10-24 |

The two fixes named in the spec **are still not merged**, and there is a third:

| Fix | Without it |
|---|---|
| [#2](https://github.com/focale-editor/stylet/pull/2) iPad | No native data at all. On an iPad Pro M5, 2,571 of 2,571 events came from Flutter |
| [#3](https://github.com/focale-editor/stylet/pull/3) iPad | Native data can stop in the middle of a stroke. The author didn't test this one separately |
| [#4](https://github.com/focale-editor/stylet/pull/4) Windows | No native data at all. Stylet listens to the outer window, but pen messages go to the inner one |

### Platform by platform

| Platform | README | Evidence | 0.1.4 | With the fixes |
|---|---|---|---|---|
| Windows | Full | Reported broken; the source agrees | **Fails** tilt and every point | Reported working by the fix's author |
| iPad | Full | Reported broken on a real device | **Fails** hover angle, roll, prediction, every point, double-tap, squeeze | Hover angle and roll reported working |
| Android | Full | Source only | Looks right | |
| macOS | Full | Source only | Looks right | |
| Linux | Full | Source only | Looks right | |

When native data is missing, Stylet **silently** falls back to Flutter's events, so drawing still works and nobody notices. Our app must check that native points arrive, and show it in diagnostics.

### Against the latency target

Stylet adds little time (estimated under 1 ms). It loses points instead:

- **`StyletListener` gives one point per Flutter event.** The extra points are only in `nativeMotions` (read in the source). The spec's plan to use `StyletListener` alone would draw corners as straight lines. We should draw from `nativeMotions`, and use `StyletListener` when there are none.
- **It can pair the wrong points.** Where the system gives no shared ID, it accepts a native point up to 120 ms old and 8 pixels away. Drawing from `nativeMotions` avoids this too.
- **Palm rejection isn't in Stylet.** That is our code on every platform, with or without it.

### Features

| | Windows | Android | iPad | macOS | Linux |
|---|---|---|---|---|---|
| Must: pressure, tilt, hover | With #4 | Yes | With #2 | Yes | Yes |
| Must: barrel rotation, if the pen has it | With #4 | Yes | With #2, Pencil Pro | Yes | Yes |
| Must: eraser end | Yes | Yes | **Impossible**: no Pencil has one | Yes | Yes |
| Must: pen-only mode | Our code | Our code | Our code | Our code | Our code |
| Should: double-tap, squeeze | | | With #2 | | |
| Should: S Pen side button | | Yes | | | |
| Should: S Pen air actions | | No | | | |

"Yes" means present in the source, not tested. **Leave out air actions.** They need Samsung's separate SDK, last updated in 2019, and Samsung [lists](https://www.samsung.com/us/support/answer/ANS00084724/) the newest Tab S11 pens as not supporting them.

### Verdict

By your framework, 0.1.4 has at most 3 of 5 platforms working, which means native bridges or a hybrid. I recommend the hybrid:

1. **Fork Stylet, add the three fixes, pin that commit.** Nothing else changes in the fork. This is what we did for Loro.
2. **Keep it behind one interface**, `PenInput`, so one platform can be replaced alone.
3. **If a platform fails its device test in Phase 2**, use the fallback below on that platform only.

No crash or data loss is reported, so there's no case for writing all five bridges now. Its two failures are in how it attaches to the window, and each fix is under 65 lines.

**Risk:** if the author stays silent, we maintain the fork. The Windows, Android, and iPad parts are about 500 to 700 lines each, without the Wacom and prediction extras.

## F. Fallback per platform

Every fallback starts from Flutter's own events, so it only adds what is missing in [D](#d-what-flutter-delivers-without-stylet).

| Platform | Bridge | Adds | Still missing | Lines |
|---|---|---|---|---|
| Windows | `GetPointerPenInfoHistory` on the inner window | Tilt, every point | Nothing required | 250 |
| Android | `MotionEvent` history, AndroidX prediction | Every point, rotation, prediction | Nothing required | 250 |
| iPad | `UITouch` and hover recognizer; `UIPencilInteraction` for gestures | Hover angle, roll, every point, prediction, double-tap, squeeze | Eraser end (hardware) | 350 |
| macOS | `NSEvent` tablet events | Everything: Flutter gives nothing | Nothing required | 250 |
| Linux | GTK tilt first; Wayland `tablet-v2` only if that isn't enough | Tilt | Every point, if GTK merges them | 100, or 900 with Wayland |

Line counts are estimated from the matching parts of Stylet. Each also shares about 150 lines of Dart.

**Corrections to the plan:** `UIPencilInteraction` reports **only** double-tap and squeeze; pressure, angle, and roll come from `UITouch`. `androidx.ink` is a drawing library, so reading the pen on Android doesn't need it.

**Deferred in every fallback:** air actions, tablet pad buttons, Wacom touch rings, airbrush wheel.

### Time

I would write these. All figures are guesses.

| | My work, including builds | Your work, with the device |
|---|---|---|
| Windows, Android, macOS | About 1 hour each | 1 to 2 hours each |
| iPad | 1 to 2 hours | 1 to 2 hours |
| Linux | Under 1 hour, or 2 to 3 with Wayland | 1 to 2 hours |

So one failure in Phase 2 costs about a day, mostly testing, and all five cost about a week. **Hardware is the real cost.** iPad and macOS need a Mac to build, and each platform needs its pen. Without them the fallback can be written but not trusted.

A native drawing layer on Android or iPad, the last resort for latency, is different: several days, and a second version of every brush.

## G. Spike plan for Turn 3

No pen or touch device is connected to this computer, but Windows can [inject a synthetic pen](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-injectsyntheticpointerinput).

### Part 1: Dart command line, nothing to install

| # | Test | Pass | If it fails |
|---|---|---|---|
| 1 | Add points at 300 Hz to a stroke that already has 10,000 | Under 1 ms per frame, 99th percentile | BLOCKER |
| 2 | Mix Flutter points, native points, and late corrections, in random order | Every point once, in order | BLOCKER |
| 3 | Random strokes with predictions, corrections, and cancels | No predicted point is ever sent or saved; no tail after pen-up | BLOCKER |
| 4 | Native points stop in the middle of a stroke | The stroke continues from Flutter's points, and diagnostics say so | BLOCKER |
| 5 | Pen-only mode: palm before pen, palm after pen, two-finger pan, pen leaves, cancel | A palm never draws; panning still works | BLOCKER |
| 6 | Eraser end and eraser button, with each combination of Windows flags | Both erase | BLOCKER |
| 7 | Inject 120 pen points into a window made through `dart:ffi`, with a slow reader | All 120 come back from the history | WARNING: change the Windows fallback |
| 8 | Same, timing injection to Dart | Under 2 ms, 95th percentile | WARNING |

This proves our logic and the Windows fallback. It **can't** run Stylet or measure anything on a screen.

### Part 2: a small Flutter app on Windows

It needs the Flutter SDK, which isn't installed. A C++ compiler folder is present, but not tested. Stylet is already in ADR-001, so it isn't a new dependency.

| # | Test | Pass | If it fails |
|---|---|---|---|
| 9 | Stylet 0.1.4 with a synthetic pen | Confirms no native points arrive | Good news: the fork needs one fix less |
| 10 | Stylet with the three fixes, with and without a slow app | All 120 points arrive | BLOCKER for Stylet on Windows |
| 11 | Pen-down until Flutter finishes drawing the frame, 200 strokes at 144 Hz and 60 Hz | Under 2 frames + 5 ms, 95th percentile. The third frame is the compositor, which Flutter can't see | BLOCKER |
| 12 | Same, with 500 finished strokes on the board | Same limit | BLOCKER |

### What neither part can show

Real pens, Android, iPad, macOS, Linux, Bluetooth, the system's palm rejection, the compositor's share, and what the eye sees. Those stay in the Phase 2 device test: film the pen and screen at 240 frames per second, which is accurate to about 4 ms.

Spec §4.1 also asks for a pen spike on **three** platforms in Phase 0. Here it can only be one.

**So the spike can show that 30 ms isn't ruled out. It can't show that it is met.**

## H. Design questions

1. **Target.** Replace "under 30 ms" with "95% within 3 frames + 5 ms": 30 ms at 120 Hz, 55 ms at 60 Hz? **I recommend yes.** Keeping 30 ms everywhere fails every 60 Hz screen, including many iPads.
2. **Stylet.** A fork with the three fixes, pinned? **I recommend yes.** It means a new public repo under your account. The alternatives are waiting for the author, or writing Windows and iPad bridges now.
3. **Flutter.** Install SDK 3.50.4 on this computer for Part 2? **I recommend yes.** Without it, Turn 3 can't test Stylet at all, and its first real test moves to Phase 2.
4. **Eraser on iPad.** No Pencil has an eraser end. Is double-tap plus an eraser button on the toolbar enough for R2 there? **I recommend yes.** The first-generation and USB-C Pencils have no double-tap, so the button must always be there.

## I. Changes for Turn 4

- **Spec §4.1:** the new target, how it is measured, and a Phase 0 pen spike on Windows only.
- **Spec §2.4 and §2.5:** draw from `nativeMotions`. Stylet has no S Pen squeeze or double-tap. PencilKit is a separate drawing engine, not a fallback for ours.
- **Spec §2.6:** the third fix (#3), the fork, Flutter's own events as the first fallback, and lost points as a new risk ([#198864](https://github.com/flutter/flutter/issues/198864), [#196868](https://github.com/flutter/flutter/pull/196868)).
- **Spec §2.1, R2:** the eraser end applies only to pens that have one.
- **ADR-001:** Flutter 3.50.4 and the Stylet fork, then Accepted.
- **Skills:** create `nibroom-pen`; add the new Flutter version to `nibroom-architecture`.
