# Releases

Nothing has been released yet. This is the plan for v0.1.

## Where

**GitHub Releases:** an MSI or EXE for Windows, and an APK for Android. No Microsoft Store and no Google Play before v0.2.

## Before the first public release

- [ ] **External review of our cryptographic code.** Not yet secured. A file on the Releases page is public, so this comes first ([ADR-002](docs/adr/ADR-002-board-identity-and-keys.md)). Until then, give test builds directly to people you know.
- [ ] Pen test on real hardware for Windows and Android. If one wasn't possible, say so in the release notes ([ADR-001](docs/adr/ADR-001-stack.md#pen-input)).
- [ ] License texts of all dependencies are included ([NOTICE](NOTICE)). Flutter's own list misses the Rust libraries and part of `archive`, so the app must add them ([ADR-001](docs/adr/ADR-001-stack.md#transitive-dependencies)).
- [ ] [SECURITY.md](SECURITY.md) names the supported versions and response times.
- [ ] Every file is built by CI from a tag, with checksums and a signed record of where it was built.

## Installing on Windows

The installer won't have a paid certificate, so Windows warns about it.

- Right-click the downloaded file, open **Properties**, and tick **Unblock**. Or choose **More info**, then **Run anyway** in the warning.
- **With Smart App Control on, it may not install at all.** Microsoft [offers no exception for a single app](https://support.microsoft.com/windows/smart-app-control-faq-285ea03d-fa88-4d56-882e-6698afdb7003). Don't tell people to turn it off for us.

## Installing on Android

- Allow your browser or file manager to **install unknown apps**, then open the APK.
- **Google is changing this.** From 2027, apps from outside the Play Store must come from a registered developer on most devices ([Google](https://android-developers.googleblog.com/2026/03/android-developer-verification-rolling-out-to-all-developers.html)). Without that, people need a one-time advanced setup, or a computer with ADB. A free account for hobbyists covers [up to 20 devices](https://developer.android.com/developer-verification/guides/faq). Check the rules again before release.
- **Keep the APK signing key safe, with a backup.** Android only installs an update that is signed with the same key. Never put it in the repository.
