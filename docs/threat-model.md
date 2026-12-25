# Nibroom threat model

**Assumption:** the attacker has the source code, the protocol, and these docs. Nothing may depend on them being secret.

| Threat | What it means for Nibroom |
|---|---|
| LAN attacker | Can see, record, and alter traffic on the same network. A key derived only from the 6-digit PIN can be guessed offline from a recording, so every join uses CPace, a PAKE ([ADR-002](adr/ADR-002-board-identity-and-keys.md)). An active attacker who can also see the PIN can still intercept a PIN-only join; QR joins are protected. Fake advertisements can delay finding the host, by about 31 seconds per 1,000. **Blocks any public release** until the cryptographic code has had an outside review. |
| Rogue peer | Someone who was approved, or tricked the host into approving them, and then misbehaves. They hold the board key until they are kicked and it is replaced. As host, they can show members different boards and hide it until someone else hosts. They can also send edits under the id of a member who is offline, which is noticed when that member returns ([ADR-006](adr/ADR-006-transport.md)). They can't claim a connected member's id, and they can't push aside a host in use, but a kicked member can still fool members who were offline during the kick ([ADR-003](adr/ADR-003-host-migration.md)). |
| Malicious client | Anyone can build a modified client. Limits enforced only in the client, such as read-only mode or a self-reported device fingerprint, can be bypassed. Every peer must treat incoming messages as untrusted. Floods are read slowly instead of disconnected, frames are limited to 64 KB, and at most 32 connections may be unproven ([ADR-006](adr/ADR-006-transport.md)). |
| Supply chain | Dependencies, pull requests, CI workflows, and release artifacts are all public attack surface. Rules: no secrets in the repo or in PR workflows; no `pull_request_target` running PR code; signing via OIDC or maintainer-held keys; signed releases on tag. |
| Public disclosure | Issues are visible to everyone, so vulnerabilities need a private reporting route in `SECURITY.md`. |
| Data at rest | Boards are stored in plaintext by default (spec Section 3.5). |
| Denied firewall | The OS firewall may block hosting. The app must explain this, not ask users to turn the firewall off. |

`SECURITY.md` must link here.

## Open
- Outside review of the custom cryptographic code (ADR-002).
