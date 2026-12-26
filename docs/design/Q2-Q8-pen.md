# Q2 and Q8: Pen latency and Stylet

**Status:** Accepted for Phase 0, see [ADR-001](../adr/ADR-001-stack.md#pen-input). The [spike](#i-spike-results) passed on Windows with a simulated pen. Real pens come in Phase 2.
**Covers:** spec §2.1 (R2 to R5), §2.6, and the Phase 2 gate in §4.1.
**Security:** pen input stays on the device, so there is nothing to encrypt or authenticate here. Strokes from other people are covered by [Q5](Q5-element-model.md).

**Only section [I](#i-spike-results) was measured by us**, on one Windows computer with a 144 Hz screen and a simulated pen. Every other number has a label: "calculated" (from the formula in [A](#a-what-30-ms-means)), "estimated" (my judgment, no measurement), or "reported" (someone else's figure, linked). "Read in the source" means Flutter 3.50.4 or Stylet 0.1.4, checked on 2026-12-26.

## Answers

| Question | Answer |
|---|---|
| What does 30 ms measure? | From the system's timestamp on the pen-down event to the first frame that shows ink. The first ink is a dot, so it doesn't wait for a second point |
| Is 30 ms realistic? | At 120 Hz, yes, with about 3 ms to spare (calculated). **At 60 Hz, no**: the worst case is about 52 ms, on every platform |
| Target | 95% of stroke-starts show their first ink within **3 frames + 5 ms** of pen-down. That is 30 ms at 120 Hz and 55 ms at 60 Hz |
| Where is the time lost? | Waiting for frames. Stylet, Dart, and our own code are about 2 ms of it (estimated) |
| Prediction? | Yes, on Android and iPad, where the system provides it. It hides lag while the pen moves, but doesn't change the pen-down number |
| Bluetooth? | Outside the 30 ms. The Pencil's position doesn't wait for it; pressure may be corrected a moment later |
| Does Stylet work today? | Version 0.1.4 is reported broken on **Windows and iPad**. The spike confirmed Windows. The other three look right in the source, but I found no test on a real device |
| Keep Stylet? | Yes, but pinned to a small fork with the three waiting fixes. Flutter's own pen events are the fallback, plus a small bridge where they fall short |

## A. What 30 ms means

### Two numbers, not one

| | Starts | Ends | Used for |
|---|---|---|---|
| **Pen-down** | System timestamp of the pen-down event | First frame presented with ink from it | The Phase 2 gate |
| **While drawing** | System timestamp of each point | First frame presented with that point | Checked too, same limit |

Only the start of a stroke counts, because a long stroke takes many frames to draw. Report the median and the 95th percentile over at least 200 stroke-starts, never the average alone.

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

**At 60 Hz, prediction is what makes the pen feel fast.** The target there is 55 ms (a limit, not a measurement), which is easy to see. On Windows, macOS, and Linux there is no prediction, so a 60 Hz screen will feel slow on them.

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
- **`StyletListener` can be one point behind.** On Windows, Flutter's event arrives just before the native one, so it is paired with the point before it. In the spike, a slow stroke had the wrong pressure on 98 of 100 points. Drawing from `nativeMotions` avoids this too.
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

**This is the plan as written before the spike.** The scope then grew to include the fallback test, prediction, and the fork. What ran, and the results, are in [I](#i-spike-results).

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

## H. Decisions

Made on 2026-12-26:

1. **Target:** "95% of stroke-starts show their first ink within 3 frames + 5 ms of pen-down."
2. **Stylet:** [our fork](https://github.com/Darya-D-H/stylet), tag `v0.1.4+nibroom.1`, with the three fixes and nothing else. The original authors stay credited on them.
3. **Flutter:** 3.50.4.
4. **Eraser:** every device has an eraser control. It is the pen's eraser end where there is one, otherwise a button in the app plus a pen gesture.

| | Eraser |
|---|---|
| Windows | Eraser end (Surface Pen), or the button |
| macOS, Linux | Eraser end (Wacom), or the button |
| Android | S Pen side button switches to the eraser; the button is always there |
| iPad | Button, plus double-tap (Pencil 2) or squeeze (Pencil Pro). No Pencil has an eraser end |

5. **Phase 0 gate:** the pen spike runs on Windows with a simulated pen. Real pens, screens, pressure, Bluetooth, and palm rejection move to Phase 2, and must pass before Phase 2 ends.

**Losing points isn't a fourth fix for the fork.** `StyletListener` gives one point per Flutter event by design. Our code reads `nativeMotions` instead, so it is a rule for `nibroom-pen`.

## I. Spike results

**No blocker is left. One was found and fixed, and one rule has to change.** The code is in `spike/pen`: a Flutter app, driven by a pen that Windows simulates. 21 tests, all pass.

"Measured" means one laptop: 144 Hz screen, RTX 5060, profile build. **Every number is a simulated pen measurement**, and real pens may differ.

### Pen-down to first ink

200 stroke-starts per run, at random moments between frames, in milliseconds. From the last full test run:

| Stage, counted from the pen-down | Median | 95% | Worst |
|---|---|---|---|
| Event reaches Dart | 0.9 | 1.2 | 1.6 |
| Next frame starts | 5.4 | 8.6 | 9.7 |
| Dart has built it | 5.5 | 8.7 | 9.8 |
| Flutter has drawn it | 5.9 | 9.1 | 10.2 |
| **Ink is readable on the desktop** | **9.7** | **14.9** | **17.3** |
| Same, with 500 strokes on the board | 9.5 | 14.2 | 17.9 |
| *Calculated at 144 Hz* | *19* | | *23* |
| *Target at 144 Hz* | | *26* | |

- Over all five runs of the spike, the 95th percentile was 14.2 to 15.2 ms, and the worst single stroke was 20.8 ms.
- A later run while a full-screen game was using the computer gave 10.6 ms, 16.3 ms, and 34.8 ms on an empty board. The target still held. In that run, Flutter's own events lost a few points even though Dart wasn't blocked (36 of 40, and 237 of 240); the native stream kept all 40.
- **Clean baseline** (2026-12-26, after the build tools were installed, computer otherwise idle): all 21 tests pass. First ink took 10.8, 15.1, and 19.0 ms on an empty board, and 10.4, 15.9, and 21.6 ms with 500 strokes (median, 95%, worst).
- The last stage reads the pixel back from the desktop, so it includes the compositor but not the screen itself.
- A simulated pen skips the digitizer and its driver. The target doesn't count those either, so that doesn't explain the gap to the calculation.
- **The calculation was too careful for this computer.** Drawing and the compositor together took under one frame, not two.
- At 120 Hz and 60 Hz the same computer would need about 18 ms and 35 ms for 95% (**calculated**: 1.6 ms plus two frames, which gives 15 ms at 144 Hz, as measured). No other refresh rate was measured, because that means changing the display settings.
- A slower tablet will be slower, so the target stays as it is.

While drawing, a point reaches the frame that shows it in 4.0 ms (median) and 7.9 ms (95%), not counting the compositor.

### Tests

| Test | Result |
|---|---|
| Fast curves, 20 × 240 points at 240 Hz | PASS: 4,800 of 4,800, in order, in the right place |
| Same, with Dart blocked for 45 ms at a time | PASS: 4,800 of 4,800 native points. **Flutter's own events: about 1,550** |
| Simplified line | PASS: never more than 0.3 pixels off. It saved nothing on these curves, because every point mattered |
| Native points stop in the middle of a stroke | PASS (logic only) |
| Windows fix (#4) | PASS: native points go from 0 of 40 to 40 of 40 |
| Eraser end and eraser button | PASS |
| Pen-only mode | PASS (logic only) |
| Predicted points never saved | PASS (logic only) |
| Stylet's own Dart tests on the fork | 20 pass; 1 is skipped, a macOS test |
| Silent fallback, rule as first written | **FAIL**, see below |
| Silent fallback, new rule | PASS on both versions |
| Prediction on Windows | WARNING: not available |

### The silent-fallback rule changed

The first rule was: warn if pressure and tilt are always 0. With Stylet 0.1.4, where the native data really is missing, **it doesn't fire**, because Flutter's basic events still carry pressure. With the working fork, it fires for a hovering pen, whose pressure is always 0, and for a pen without pressure.

**New rule, accepted 2026-12-26:** *Detect silent pen fallback by arrival, not by values. While a pen hovers or draws, count Flutter's pen events since the last native point. At 4, Stylet has fallen back: warn, log, and draw from Flutter's events. A stroke that ends without any native point counts too. Do not silently degrade.*

With the working fork, that count never passed 2. With 0.1.4, the rule fired for every kind of pen. It can't run at app start, because nothing arrives until a pen is near. It runs from the pen's first movement, usually before it touches.

### Finished ink must be kept as an image

With 500 finished strokes on the board, first ink took **96 ms**, against a target of 26. Flutter drew all of them again in every frame, although they hadn't changed. A `RepaintBoundary`, which the spec relies on, didn't prevent it.

Keeping finished ink as one image brought it back to 10 ms, with no pixel different. The same trick keeps a stroke of 10,000 points under 1 ms per frame, instead of 22 ms.

**Still open for Phase 1:** the spike's board can't pan or zoom. That needs image tiles, redrawn when the zoom changes.

### Prediction on Windows

**Confirmed as a gap.** Stylet reports no prediction, and none arrived. It has an option, off by default, that needs experimental Microsoft packages. I didn't install them. So there was no difference between perceived and measured latency to compare.

### Building on Windows

**`flutter build windows` works since 2026-12-26**, in release and profile mode. It needed the "Desktop development with C++" workload in Visual Studio and Windows Developer Mode ([setup](../adr/ADR-001-stack.md#setup)).

The spike ran before that, so it calls the compiler directly (`tool/build.dart`). It keeps that script, because it also builds the version with the unfixed Stylet for comparison. The real app should use the normal build. Stylet's own C++ tests **weren't run**, because they need a download of GoogleTest. The fork's README says so. Run them before proposing the fork's changes upstream.

### Not tested

- Real pens, real tablets, real pressure, real Bluetooth, the system's palm rejection
- Real 60 Hz and 120 Hz screens
- Android, iPad, macOS, and Linux. **The two iPad fixes in the fork have never been compiled by us**
- Saving the stroke to the shared board. Q5's spike covers that

## J. Changes made in Turn 4

- **Spec §4.1:** the new target, how it is measured, and the Phase 0 gate from [H](#h-decisions).
- **Spec §2.4 and §2.5:** draw from `nativeMotions`, and keep finished ink as images, not only behind a `RepaintBoundary`. Stylet has no S Pen squeeze or double-tap. PencilKit is a separate drawing engine, not a fallback for ours.
- **Spec §2.6:** the third fix (#3), the fork, Flutter's own events as the first fallback, and lost points as a new risk ([#198864](https://github.com/flutter/flutter/issues/198864), [#196868](https://github.com/flutter/flutter/pull/196868)).
- **Spec §2.1, R2:** "Pressure, tilt, hover, barrel rotation, and an eraser control (physical eraser end where the pen has one — Surface Pen, Wacom — otherwise UI button + pen gesture)."
- **ADR-001:** Flutter 3.50.4, the Stylet fork and its MIT license, then "Accepted for Phase 0". Pens on real hardware must be checked before Phase 2 ends.
- **Skills:** create `nibroom-pen` with the eraser table and the new fallback rule; add the Flutter version to `nibroom-architecture` and the pen spike to `verify`.
