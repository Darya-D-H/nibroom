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
- Passing means exit code 0 and no skipped tests.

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

## Anti-patterns
- Treating the spike as proof that the code is safe to release. It needs an outside review first.

## Decisions that affect this
- ADR-001: Application stack. It has the Dart setup note.
- ADR-002: Board identity and keys. This spike is its evidence.

## Open questions
- Build commands per platform (with the first Flutter project)
- Two clients syncing a stroke and a sticky note (with the CRDT spike)
- Pen fixture test (with the pen spike)
