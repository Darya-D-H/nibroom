# Phase 1 plan: Foundation

**Status:** Approved on 2026-12-28, with the changes marked in B, E, F, and G.
**Based on:** spec [Section 4.1](../../Nibroom-Spec-v1.md), ADR-001 to ADR-007, and the [v0.1 scope](Q6-mvp-scope.md).

Phase 1 is done when both are true:

1. **Two real devices**, Windows and Android, sync a stroke and a sticky note over a local network without internet, and find each other with mDNS.
2. **An automated test** passes in CI: a host and at least two clients converge after random edits.

## A. What I checked first

### Android motion prediction: no problem
`androidx.input:input-motionprediction` 1.0.0 brings 16 more packages (AndroidX, Kotlin, and one from Guava). **All 17 are Apache-2.0,** read from each package's published description on 2026-12-28. A real build may pick newer versions of some of them, so the list is checked once more against the first APK.

### `material_ui`: use it
**Recommendation: use `material_ui`, not the built-in Material library.**

| Question | Answer |
|---|---|
| Stable or preview? | **Stable.** 1.0.0 came out on 2026-08-12, from the Flutter team. Now 1.14.0 |
| The built-in one? | [Formally deprecated in Flutter 3.50](https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui), the version we use, and frozen since 3.44. The Flutter team plans to [delete it later](https://flutter.dev/blog/flutters-material-and-cupertino-code-freeze). I found no date |
| Churn? | Often updated, about once a week, but with semantic versioning, and no entry in its changelog is marked as breaking. Some defaults do change: 1.12.0 made the background behind dialogs lighter |
| Migration later? | Starting with it means none. Starting with the built-in library means migrating a growing app |
| Known problem? | Generated translations fail in Flutter 3.50.0 and 3.50.1. We use 3.50.4 |
| License? | BSD-3-Clause, and its dependencies are already checked (ADR-001) |

The lock file fixes the version, so a weekly release changes nothing until we update on purpose. This goes into ADR-001 with step 2.

## B. Steps and gates

Each step starts only after the gate before it has passed.

### Step 1. Two real devices

**1a. Build the APK.** Add Android to `spike/demo` and run `flutter build apk`. The likely trouble spots are Loro, which is compiled from Rust for Android, and our Stylet fork, which has never been built for Android.

*Gate:* the APK installs, opens, and draws on the tablet. Its real dependency list is checked for licenses.

**1b. Make the demo ready for a network.** It is still the spike, and still throwaway:
- Listen on the local network. Today it accepts connections from the same computer only.
- Advertise and find boards with `bonsoir`, following the record in the [Q4 design](Q4-transport-and-discovery.md). Address and PIN stay as the fallback.
- List the host's own addresses in the mDNS record too (`a`, up to three). On this computer, mDNS answered with the address of a virtual VMware adapter, which other devices can't reach (measured). The joiner tries the address from mDNS first and the listed ones second, and logs which one worked. If the test confirms this, `a` goes into ADR-006.
- Write a log on both devices: what was found, how long it took, and why something failed.

*Gate:* the existing two-window test still passes.

**1c. The test.** The network has no internet, and nothing is simulated.

| # | Test | Passes when |
|---|---|---|
| 1 | The tablet hosts, Windows joins from the list | Stroke and note appear on both, both ways, and the boards are equal |
| 2 | Windows hosts, the tablet joins from the list | Same |
| 3 | Join with address and PIN | Same |
| 4 | Wait 30 seconds before letting someone in | They still get in |
| 5 | Wi-Fi off and on again on the tablet | Recorded only. Reconnecting is built in step 3 |

*Gate:* tests 1 to 4 pass. **If mDNS fails in one direction, I stop and report** instead of working around it, because it changes the discovery design.

### Step 2. Repository and CI

```
apps/nibroom/       the Flutter app: screens, canvas, pen, discovery
packages/pairing/   the handshake and keys, pure Dart
packages/core/      messages, relay, board, and storage, pure Dart
spike/              stays as evidence, outside the workspace
```

- **Why three parts:** the outside crypto review gets one small package with one dependency. `core` has no Flutter in it, so its tests run fast. More packages would only add upkeep.
- **Tool:** Dart's own pub workspaces, with one lock file. No Melos.

| CI job | Runs on | Blocks a merge? |
|---|---|---|
| Format, lint, unit and property tests | Every PR | Yes |
| Build Windows and Android | Every PR | Yes |
| Build macOS, Linux, and iOS (unsigned) | Every PR | No, but a failure is visible |
| Build and test the `loro_crdt` fork on five platforms | A change of its version | No |
| Benchmark: time to converge | `main` | No. Shared machines vary too much, so it reports numbers and fails only on a large jump |
| Release files | Tag | See [D](#d-release-files-before-the-crypto-review) |

- **Safety:** no secrets in any PR job, read-only permissions, no `pull_request_target`, and every action pinned to a commit.
- **The rule "Windows and Android green to merge" needs pull requests** and a protected `main`. Until now I committed directly to `main`.

*Gate:* a PR with a deliberate error can't be merged, and a clean one can. All five platforms build, or a red one has a recorded reason.

### Step 3. Pairing and relay

Written new from the ADRs. The spikes are the reference and are not copied, because they are throwaway code. Their tests move over.

- **Pairing (ADR-002):** CPace, HKDF keys, AES-256-GCM, one key and one counter per direction, and approval by the host.
- **Two time limits, not one:** 10 seconds to prove the secret, then 60 for a person to approve.
- **Relay (ADR-006):** 5-second heartbeat, 200 frames and 2 MB per second per connection by reading more slowly, 64 KB frames, and all connection limits.
- **Peer id:** derived from a random token that is made at each opening and kept only in memory. It is **not** derived from the board key, because then two devices could get the same id.
- **Board comparison:** after each sync, and after 2 quiet seconds, at most every 30 seconds.
- **Reconnecting** to the same host, without a new approval.
- **EPHEMERAL messages:** the relay passes on cursors and strokes in progress. A stroke is sent in chunks, each key at least 2 ms apart, and is saved to the board only when the pen lifts. Predicted points stay on the device and are never sent. Phase 1 builds and tests this without drawing it. **Phase 2 draws it,** so others see a stroke while it is being made.
- **Display name:** sent in JOIN, and it can be changed while connected. That needs one new message (RENAME, member to host). The host checks it like the name in JOIN and sends everyone the new MEMBERS list. The number goes into ADR-006 with this step.

*Gate:* the published CPace test values pass, and so do the ported Q7 and Q4 tests. Every defense is removed once, and a test must fail each time.

### Step 4. Board and saving

- **Element model (ADR-005):** an element map and an order list, creating in two commits, deleting by hiding, and per-user undo.
- **Presence:** connect the store for cursors and strokes in progress to the messages from step 3.
- **Saving (ADR-007):** SQLite with `board_id`, numbered updates, two verified snapshots, and no compacting past a gap.
- **App:** only what is needed to use this: host, join, let in, draw, note, reopen. The real canvas and pen come in Phase 2.

*Gate:* the ported Q1, Q5, and Q10 tests pass, including killing the app while it saves. Then test 1 from step 1c is repeated on the two devices with the real app.

### Step 5. Convergence test

- A host and 2 to 4 clients, 200 random sessions: every kind of edit, undo, members leaving and returning, and restarts from disk.
- After each session, all boards must have the same hash, and no accepted edit may be missing. Equal but empty boards would otherwise pass.
- Every session prints its seed, so a failure can be repeated. Our own generator, no new package.
- It must notice a deliberately broken sync.

*Gate:* green in CI. **Phase 1 ends here,** and I stop before Phase 2.

## C. What the two-device test needs from you

**Before step 1a**
- **Tools on this computer.** Nothing for Android is installed. I would install:
  - Java: Eclipse Temurin JDK 17
  - Google's Android command-line tools, with platform tools, platform 36, build tools, CMake, and NDK 28.2.13676358
  - Rust's Android targets
- They take several gigabytes (estimated). 84 GB are free. Android Studio isn't needed.
- **You accept Google's Android SDK license yourself.** I give you the command.
- **The tablet:** turn on Developer options and USB debugging, connect it by USB, and confirm the prompt on its screen. You can turn both off again afterwards.

**For step 1c**
- **Wi-Fi without internet:** your normal router with its internet cable unplugged. Not a guest network, because those often keep devices apart.
- **I will be offline during the test.** I run on this computer, so I can't see or help until the internet is back. You get a short checklist first, and both devices keep logs that I read afterwards.
- **Windows firewall:** your Wi-Fi is set to "Public", and incoming connections are blocked. The first time the app hosts, Windows should ask. Choose **Allow** yourself. If it doesn't ask, test 2 will show that, and the app needs better guidance.
- **If the tablet says the Wi-Fi has no internet,** choose to stay connected.

Android's new [local network permission](https://developer.android.com/privacy-and-security/local-network-permission) applies to apps that target Android 17. Flutter 3.50.4 targets 16, so the tablet shouldn't ask yet. The app needs it before we move to 17.

## D. Release files before the crypto review

[RELEASE.md](../../RELEASE.md) says: nothing public before the outside crypto review. Signed files on a tag can still be prepared, if nobody else can download them.

- **CI's own file storage is not private.** In a public repository, [anyone signed in to GitHub](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts) can download it. So CI never stores app files there.
- **Draft releases are private enough:** [only people with push access](https://docs.github.com/en/rest/releases/releases) see them.

| When | What a tag does |
|---|---|
| Phase 1 | The job is built and tried without a tag. It builds both apps, makes checksums, and throws the files away |
| Until the review is done | A tag may create a **draft** release. The job can't publish |
| After the review | You publish the draft by hand |

**Signing:** you keep the Android key on your own computer, outside the repository, and sign there. No key is ever in GitHub. [RELEASE.md](../../RELEASE.md#the-android-signing-key) says where it is. Windows files get checksums and GitHub's record of where they were built, because v0.1 has no paid certificate. Friends get test builds from you directly.

## E. Differences from the spec

- **Saving moves from Phase 3 to Phase 1,** as you asked. Presence moves partly.
- **"Host this board" is in Phase 3,** next to reconnecting across hosts. The message numbers are reserved from the start, so nothing has to change later.
- **Kicking is v0.2,** as in spec Section 3.4. It isn't part of any v0.1 phase.
- **Pen tools and colors are Phase 2:** pen with pressure width, stroke eraser, rectangle, ellipse, line, arrow, text, and sticky notes, with a color per tool. Each person also has a cursor color.
- **Scanning QR codes** needs a camera package that isn't chosen. Phase 1 builds the handshake for it, and the camera comes in Phase 3.
- **Section 4.3 names `fast_check` and `toxiproxy`.** The spikes didn't need them, and neither does Phase 1.

Spec Section 4.1 is updated to match.

## F. Risks

| Risk | What happens then |
|---|---|
| Loro or Stylet doesn't build for Android | Found in 1a, before anything depends on it |
| mDNS works in one direction only, or not at all | Stop and report. QR code and address still work, but the design changes |
| Loro makes CI slow. Its first build took about 5 minutes here | Keep the compiled result between runs |
| The new code has a flaw the spikes didn't | Ported tests, and each defense removed once. That doesn't replace the outside review |
| Nobody can look up later who drew something. Elements store no author in v0.1 (ADR-005), so only live cursors and colors show it, and colors can be changed | Accepted. If it's wanted later, a small change to ADR-005 adds an optional author field, as a hint and not as proof |
| The 0.2 s target is still missed (up to 4.1 s in the spike) | Known, and planned for Phase 2 (ADR-006) |

## G. Decisions

All made on 2026-12-28.

1. **Android tools:** installed as listed in C.
2. **Pull requests from now on,** with a protected `main`. The coding agent opens them, and the maintainer merges.
3. **"Host this board" in Phase 3, kicking in v0.2.**
4. **Release files as in D.** The maintainer keeps the Android key.
5. **`material_ui`** is accepted, and so are the licenses of the motion prediction packages.
