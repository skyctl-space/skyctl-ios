# 0006. Plain http only to private networks, in code, with ATS exceptions to match

- Status: Accepted
- Date: 2026-12-29 (reconstructed from the code on 2027-01-02)

## Context

A box speaks plain http on a private network, and a web view and `URLSession` refuse plain http under App Transport Security (ATS) unless told otherwise. A blanket exception (`NSAllowsArbitraryLoads`) would let the page and the app talk plain http to the internet, and the app store asks for a reason for it.

## Decision

The rule is in code first: `BoxAddress.parse` accepts plain http only for hosts on a private network (`.local`, private IPv4 ranges, link-local, Tailscale's 100.64/10 range, and the suffixes `.lan`, `.home.arpa`, `.internal`), and never for the Secure address names (`.skyctl.link`), which are https only. Everything else must be https. The ATS configuration in `SkyCtl-Info.plist` is the narrowest that lets that rule work: `NSAllowsLocalNetworking`, and `NSExceptionAllowsInsecureHTTPLoads` for those suffixes and ranges. `NSAllowsArbitraryLoads` is never used in the app. The relay's leg to the box is a raw socket, which ATS does not govern; the exceptions are for the app's own `/api/hello` probe and for a page loaded without the relay. The list must not be wider than that needs.

## Alternatives considered

- `NSAllowsArbitraryLoadsInWebContent`: the Spike test app uses it; the shipped app does not.
- https only: the box does not have a certificate on a local network.

## Consequences

The code, not ATS, is the strict part, and it is unit-tested (`testWhatIsRefused`, `testIOSLetsPlainHttpThroughWhereTheAppDoes`). Open: the review of the first version (issue #1, item 2) doubted that ATS honours CIDR ranges (`10.0.0.0/8` and the like) under `NSExceptionDomains`, and whether `.lan`, `.home.arpa` and `.internal` load without an exception on a real device; this is not confirmed either way, and the store-readiness change for the plist is a separate pull request.
