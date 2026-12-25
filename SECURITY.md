# Security policy

Nibroom is in early development and has no supported release yet.

**Please don't report vulnerabilities in public issues.** Use "Report a vulnerability" under this repository's Security tab to reach the maintainers privately.

## Known limitations

**PIN-only joins.** PIN-only joins are vulnerable to an active attacker who can see the PIN on the host's screen. Use QR when available.

**Dishonest hosts.** A dishonest host can show different members different versions of a board. Nibroom compares boards through the host, so a host that also lies about the comparison is not noticed until someone else hosts. Join only hosts you trust. If something looks wrong, compare screens in person. If you suspect the host, use Save a copy to start a new board from your own view.

## Threat model

What we defend against, and what is still open: [docs/threat-model.md](docs/threat-model.md).

This is a stub. Supported versions and response times will be added before the first release.
