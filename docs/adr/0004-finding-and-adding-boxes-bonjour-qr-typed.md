# 0004. Finding and adding boxes: Bonjour, a QR code, or typing

- Status: Accepted
- Date: 2026-12-29 (reconstructed from the code on 2027-01-02)

## Context

People have a Raspberry Pi on their Wi-Fi, a box on a hotspot, or one far away on Tailscale, and a SkyCtl on a Mac or Windows computer that does not announce itself. Whatever a neighbour announces on a network is not to be trusted.

## Decision

Three ways in, all ending in the same check:

- **Bonjour.** The app browses `_skyctl._tcp` (`BoxFinder`, declared in `NSBonjourServices`), reads the box id and name from the TXT record, and resolves the host name (not the IP, which survives a new lease). The TXT text is a hint only.
- **A QR code** from the box, read with AVFoundation (not VisionKit, which leaves out the older iPads that run iPadOS 17). It may carry a one-use pairing code (`#pair=...`), used for one page load and never stored, shown or logged.
- **A typed address.** `BoxAddress.parse` accepts a name, an IP, a Tailscale name or a Secure address, picks https for `*.ts.net` and `*.skyctl.link`, refuses user names, the phone itself (localhost, 127/8) and plain http to anything that is not private, and with no port tries 80 and then 8080.

Whatever the way, the app asks the address `GET /api/hello` (no redirects followed, 6 s limit, answer under 64 KiB, id and name cleaned of control and direction characters) before it saves anything. A box seen again must have the same id, which catches a mix-up and does not prove who the box is.

## Alternatives considered

- Only Bonjour: a computer box, a hotspot with no mDNS, and Tailscale would not be found.
- Trusting the announcement: a hostile neighbour could name itself anything.

## Consequences

iOS asks for local-network permission at first launch (`NSLocalNetworkUsageDescription`); if it is denied the list says so. `NetService` is used to resolve names and is deprecated; a move to `NWBrowser` endpoints only is possible later. IPv6 literals are refused for now.
