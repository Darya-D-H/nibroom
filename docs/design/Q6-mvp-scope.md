# Q6: MVP scope

**Status:** Accepted on 2026-12-27, see [F](#f-decisions). The spec is updated.
**Covers:** spec §3.1, §3.4, §4.1, and the platforms in R1.

Everything here is judgment, based on what the spikes proved and what they didn't. I haven't estimated how long the scope takes.

## Answers

| Question | Answer |
|---|---|
| What would we cut first? | **Platforms, before features.** Release v0.1 on Windows and Android, and add iPad, macOS, and Linux later. Then the tools that don't help prove the idea |
| What do we refuse to cut? | Secure joining, never losing work, and a pen that feels right |
| Smallest demo that proves it's worth building? | A Windows laptop and an Android tablet with a pen, on Wi-Fi without internet. Draw together, then close the laptop. The tablet takes over and nothing is lost |

**v0.1 in one sentence:** people in one room, on Windows and Android, join a board by QR code or PIN, draw on it together with a pen, and keep their work when the host leaves.

## A. Platforms

The spec wants all five at once. Our proof so far covers **one**: every spike ran only on Windows. Each further platform needs its own network permissions, pen tests on real hardware, installer, and signing.

| Platform | v0.1 | Why |
|---|---|---|
| **Windows** | Release | All spikes ran here |
| **Android** | Release | Covers tablets, where the pen matters most, and phones, whose cameras scan the QR code. Can be built on this computer. Stylet's Android code needs none of our three fixes, but has never been run by us |
| iPad, iPhone | Next | Needs Xcode, so in practice a Mac or a cloud build, plus [$99 a year](https://developer.apple.com/programs/whats-included/) to give the app to others. Two of the three Stylet fixes are for iPad, and we have never compiled them |
| macOS, Linux | After that | Less useful with a pen: most Macs and Linux computers have no pen screen, so it takes a separate tablet |

- **All five keep building in CI**, as ADR-004 already requires for our Loro fork. "Later" means not tested by hand and not released, so problems still show up early.
- **The devices for it exist:** a Windows laptop, and a Galaxy Tab S9 with S Pen.
- **Android is changing its rules.** Apps installed outside the Play Store must come from a verified developer. That was due to start in four countries in September 2026, and Google [says](https://android-developers.googleblog.com/2026/03/android-developer-verification-rolling-out-to-all-developers.html) the rest follow from 2027. Testing on our own devices still works. Registering is something you would have to do before others can install it easily.

## B. What we refuse to cut

| | Why |
|---|---|
| CPace joining, host approval, encryption | The code is public, so no release goes out without them (ADR-002) |
| Reading everything from others as hostile, and the size limits | A member could otherwise crash or fill everyone's app (ADR-005, ADR-007) |
| Saving on every device, reconnecting, and merging offline edits | Losing work once loses the user |
| **Host this board** | Otherwise the board stops for everyone when one laptop closes. The Q3 and Q7 spikes prove it, on one computer |
| "Visible on LAN" with Stop, and no internet calls | The promise of the product |
| Pen: pressure, every point, an eraser, pen-only mode, the latency target | The other promise |
| Undo of your own edits only | Without it, people are afraid to touch a shared board |
| "Save a copy" and the board comparison | The only ways to notice and repair boards that differ (ADR-006). "Save a copy" is also the only way to shrink a board |
| Accessible controls: keyboard, screen reader labels, contrast, large touch targets | Expensive to add later |

## C. The cut list

In the order I would cut. **Everything above the line is out of v0.1. Everything below it stays, unless the deadline really is three weeks.**

| # | Cut | Where it goes |
|---|---|---|
| 1 | iPad, macOS, and Linux releases | One at a time after v0.1 |
| 2 | Diamond and triangle | v0.2 |
| 3 | Lasso selection and rotating | v0.2 |
| 4 | Snap-to-grid (the grid itself stays) | v0.2 |
| 5 | Tilt shading (tilt is still stored with the stroke) | v0.2 |
| 6 | SVG and JSON in the export menu (the JSON code stays, as our way out of Loro) | v0.2 |
| 7 | Selection highlights of others, avatars, idle and drawing states (names and colors stay) | v0.2 |
| | **The line: v0.1 as recommended** | |
| 8 | Plain text boxes, because sticky notes hold text | |
| 9 | Changing the z-order by hand | |
| 10 | Live cursors (strokes in progress stay) | |
| 11 | PNG export | |
| 12 | The automatic list of nearby boards. QR code and address still work | |

Number 12 hurts most: "open the app and see the board" is in the spec's tagline. It is on the list because it depends on real networks, where nothing has been tested yet.

**The recommended v0.1 therefore has:** pen, stroke eraser, rectangle, ellipse, line, arrow, sticky notes, text boxes, select, marquee, move, resize, z-order, undo and redo, pan and zoom, grid, names and live cursors, nearby boards, QR code, PIN and address, PNG, and `.nibroom`.

## D. The demo

The Phase 0 demo (two windows sync a stroke and a sticky note) shows that the parts fit together. It doesn't show that anyone wants the product. This one does:

1. Unplug the router from the internet.
2. A Windows laptop starts a board. An Android tablet with a pen and a phone scan the QR code, and the host approves them.
3. Everyone draws at the same time.
4. Close the laptop. The tablet taps **Host this board**, and the phone continues.
5. Open the laptop again. All edits are there on all three.

**Then give it to 3 to 5 people**, as Phase 5 already plans. My suggested bar, to be adjusted:
- Everyone joins without help, within one minute.
- Nobody loses anything.
- The pen users say it feels good enough to take notes with.
- At least three would use it again, and can say for what.

If the last one fails, more features or platforms won't fix it.

## E. What this changed in the plan

1. **"Host this board" has two dates in the spec.** §3.1 offers it in v0.1, while §3.4 lists it under v0.3 and §4.1 under Phase 6. ADR-003 has decided how it works. It is now v0.1 everywhere.
2. **The Phase 2 exit needs a smaller list.** It asks for a Surface Pen, S Pen, Apple Pencil, and Wacom on macOS and Linux. It now asks for the platforms being released: a real pen on Windows, if one is available, and an S Pen on Android. Each later platform passes its own pen test before its release.
3. **A real network test moves up.** Nothing has run between two devices yet: no mDNS, phone, camera, or permission dialog. It is now the first item of Phase 1, because it is the biggest unknown left.
4. **Packages still to choose:** showing and scanning QR codes, and picking files. Each needs a license check first. Google's scanner in `mobile_scanner` isn't open source on Android (see [Q4](Q4-transport-and-discovery.md)).
5. **A public release waits for the outside review** of our cryptographic code (ADR-002). Nobody has been found for it yet. Testing with people you know doesn't have to wait.

## F. Decisions

Made on 2026-12-27:

1. **Windows and Android first.**
2. **Numbers 1 to 7 of the cut list are deferred, 8 to 12 stay.** PNG export stays on purpose: without it, people can't share a board with someone who doesn't have the app.
3. **Basic presence stays:** who is here, live cursors, and a color per person. "Who drew what" is shown by color, because everyone's pen starts in their own. Elements store no author in v0.1 (ADR-005), so the color is a hint, not proof.
4. **"Host this board" is in v0.1.**
5. **Real pens are tested on the platforms being released.** If a pen isn't available, the release notes say so.
6. **Phase 1 starts with a real Windows ↔ Android test** on a local network, without internet and without mocks.
7. **v0.1 is distributed through GitHub Releases.** No store before v0.2. See [RELEASE.md](../../RELEASE.md).

**Skills updated:** `nibroom-architecture`, `nibroom-pen`, `nibroom-testing`, `nibroom-networking`, `nibroom-security`, `verify`.
