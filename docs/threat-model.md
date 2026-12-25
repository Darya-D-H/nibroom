# Nibroom threat model

**Assumption:** the attacker has the source code, the protocol, and these docs. Nothing may depend on them being secret.

| Threat | What it means for Nibroom |
|---|---|
| LAN attacker | Can see, record, and alter traffic on the same network. A key derived only from the 6-digit PIN can be guessed offline from a recording, so joining needs a PAKE (SPAKE2) or a strong key inside the QR code. **Blocks any public release** (Q7). |
| Rogue peer | Someone who was approved, or tricked the host into approving them, and then misbehaves. |
| Malicious client | Anyone can build a modified client. Limits enforced only in the client, such as read-only mode or a self-reported device fingerprint, can be bypassed. Every peer must treat incoming messages as untrusted. |
| Supply chain | Dependencies, pull requests, CI workflows, and release artifacts are all public attack surface. Rules: no secrets in the repo or in PR workflows; no `pull_request_target` running PR code; signing via OIDC or maintainer-held keys; signed releases on tag. |
| Public disclosure | Issues are visible to everyone, so vulnerabilities need a private reporting route in `SECURITY.md`. |
| Data at rest | Boards are stored in plaintext by default (spec Section 3.5). |
| Denied firewall | The OS firewall may block hosting. The app must explain this, not ask users to turn the firewall off. |

`SECURITY.md` must link here.

## Open
- Board identity, key establishment, and proof of rejoining: Q7.
