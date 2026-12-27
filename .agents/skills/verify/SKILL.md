---
name: verify
description: The commands that prove Nibroom works. Apply before saying a change is done, and before every commit that touches code.
---

# verify

## When to use
- Before reporting that a change works
- Before committing code

## Rules
- Run the command and read its output. Don't report a result you haven't seen.
- Passing means exit code 0 and no skipped tests, except those tagged `known-issue`.

## Patterns
### Q7 handshake spike
Needs the Dart SDK, 3.10 or later; last passed with 3.14.1 on Windows. To install it on Windows (the ID `DartSDK.Dart` does not exist):

```
winget install --id Google.DartSDK -e --source winget
```

Then run from `spike/q7`:

```
dart pub get
dart analyze
dart test
```

`dart analyze` must report no issues. `dart test` checks the published CPace values, then starts host processes and joins them over loopback.

### Q3 host migration spike
Run from `spike/q3`:

```
dart pub get
dart analyze
dart test
```

It takes about a minute. It builds `build/node.exe`, runs every device as its own process, and prints how long finding the host behind 500 fakes took (must be under 30 seconds). It has only been run on Windows.

It uses the code in `spike/q7`, so run both suites after changing the handshake.

### Q1 CRDT spike
Needs Rust (rustup) as well as the Dart SDK. Run from `spike/q1`:

```
dart pub get
dart analyze
dart test
```

It tests Loro through our fork, tag `v0.1.2`. The first run compiles the Rust library, which took about 5 minutes; later runs take seconds. All 22 tests must pass. Printed Rust panic messages are not failures; the result line counts. It has only been run on Windows.

Run it after every change to the Loro version or the fork.

### Q5 element model spike
Needs Rust, like Q1. Run from `spike/q5`:

```
dart pub get
dart analyze
dart test
```

61 tests must pass and one must be skipped as a known issue. To run that one: `dart test --run-skipped -t known-issue`. It fails today. It has only been run on Windows.

Run it after every change to the Loro version, the fork, or the Q7 handshake.

### Q10 persistence spike
Needs Rust, like Q1, and Dart 3.12 or later. Run from `spike/q10`:

```
dart pub get --enforce-lockfile
dart analyze
dart build cli -t bin/worker.dart -o build
dart test
```

The first command fails if any package, including `sqflite_common_ffi` and `archive`, differs from the versions and hashes in `pubspec.lock`. If it fails, find out why before updating the file.

All 65 tests must pass, which takes about two minutes. Without the build step, the 4 tests that kill the app are skipped, and that is not a pass. It has only been run on Windows.

Run it after every change to the Loro version, the fork, or the Q5 model.

### Q4 transport spike
Needs Rust, like Q1. Run from `spike/q4`:

```
dart pub get --enforce-lockfile
dart analyze
dart build cli -t bin/node.dart -o build/node
dart test -j1
```

All 64 tests must pass, which takes about four minutes. Build again after every change in `lib` or `bin`, or the tests use the old host program. `WITHOUT=<name>` removes one defense, and a test must then fail; the names are in `lib`. It has only been run on Windows.

Run it after every change to the Loro version, the fork, the Q5 model, or the Q7 handshake.

### Pen spike (Q2 and Q8)
Windows only. Needs Flutter 3.50.4 on the PATH, and Visual Studio 2022 with the C++ tools and a Windows SDK. Run from `spike/pen`:

```
flutter pub get --enforce-lockfile
flutter analyze lib test tool
dart run tool/build.dart
flutter test
```

All 21 tests must pass, which takes about five minutes. The build step makes the app twice, with our Stylet fork and with the unfixed 0.1.4. Build again after every change in `lib`, or the tests use the old app.

**Pen tests take over the screen.** Before running them, ask the user first. Check for full-screen apps before each step. Do not run them while the user is actively using the computer.

**Simulated pen input is not sandboxed.** It can move the mouse outside the test window and affect other apps, such as selections in an editor or a full-screen game. Runtime position checks help but don't eliminate the risk. Ask before running.

Each app test refuses to start when Windows reports a full-screen app. That check can miss some, so look as well. Nobody should use the mouse during a run, and the window at the top left must stay uncovered.

Run it after every change to the Flutter version or the Stylet fork.

### Phase 0 demo
Windows only. Needs Rust, like Q1, and Flutter and Visual Studio, like the pen spike. Run from `spike/demo`:

```
flutter pub get --enforce-lockfile
flutter analyze lib test tool
flutter build windows --debug -t tool/check.dart
flutter test
```

All 5 tests must pass. Four check the mDNS record. The fifth starts the app twice, as two processes with hidden windows. They join with an address, a PIN, and an approval, then each draws a stroke and adds a note. Both boards must be equal, and both strokes must be on both canvases. It doesn't use the mouse, the keyboard, or the screen, so it is safe to run while someone works. Build again after every change in `lib` or `tool`, or in the spikes it uses.

To try it by hand: `flutter build windows`, then start `build/windows/x64/runner/Release/demo_spike.exe` twice.

The hidden windows listen on this computer only, so Windows doesn't ask about the firewall. Started by hand, the app uses the network, advertises itself with mDNS, and writes `nibroom-demo.log` to the temporary folder.

It doesn't cover two real devices, a real pen, or saving.

## Anti-patterns
- Treating the spike as proof that the code is safe to release. It needs an outside review first.

## Decisions that affect this
- ADR-001: Application stack. It has the setup notes. The pen spike is its evidence for pen input.
- ADR-002: Board identity and keys. The Q7 spike is its evidence.
- ADR-003: Host migration. The Q3 spike is its evidence.
- ADR-004: CRDT library. The Q1 spike is its evidence.
- ADR-005: Canvas element model. The Q5 spike is its evidence.
- ADR-006: Transport and discovery. The Q4 spike is its evidence.
- ADR-007: Persistence. The Q10 spike is its evidence.

## Open questions
- Build commands for the other platforms
- mDNS: no spike has used it yet
- Pen tests on real hardware, for the platforms being released (Phase 2 exit)
