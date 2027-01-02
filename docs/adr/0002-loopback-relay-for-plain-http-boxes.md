# 0002. A loopback relay for boxes that speak plain http

- Status: Accepted
- Date: 2026-12-29 (reconstructed from the code, the README, and skyctl's measurements on 2027-01-02)

## Context

A box on a private network serves plain http. Since iOS 27, WebKit runs a page loaded over plain http without its fast JavaScript compiler, unless the page comes from the device itself. SkyCtl's sky map and its image code are heavy: on the iOS 27.2 simulator the page ran 6 to 12 times slower over http, and the owner measured it about 20 times slower in Safari on an iPhone over plain http (over https on a Tailscale name it is fast). https with a private certificate was tried by the box and withdrawn (skyctl ADR 0016). Whether the same slowdown shows in this app on a real device, and the size of the gain, is still to be measured (issue #4).

## Decision

For an address whose scheme is http, the app starts a listener on `127.0.0.1` (`SkyCtl/Core/Relay.swift`) and loads the page from `http://127.0.0.1:<port>/`. The relay passes the bytes to the box as they are; the network leg is the plain http it always was. Two rules keep it safe:

- Every connection must carry a cookie with a random per-session secret (`skyctl_app_relay`, HttpOnly, SameSite=Strict, set only in this app's web view store). Without it the request is refused, so another app on the phone cannot use the relay to reach the box, for example with this phone's Tailscale identity.
- `RequestRewriter` rewrites `Host` and the page's own `Origin` to the box's, so the box's same-origin rules and the addresses it writes into QR codes are right. Any other `Origin` is left for the box to refuse. A WebSocket upgrade passes raw only after the box answers `101`; after a refusal every later request is checked again.

The relay reuses the port it had for an address (the port is part of the page's origin, and a new one would make the page forget its settings), and is opened again when the app comes back from the background. Addresses that are already https (Tailscale, Secure address) go straight to the web view, with no relay.

## Alternatives considered

- Load the http page directly: simple, but slow on iOS 27 and later.
- Ask every user to set up https: not possible on a local network without a name and a certificate; the Secure address and Tailscale are offered as better addresses where they exist (0005).
- A custom URL scheme handler (`WKURLSchemeHandler`): no WebSocket support, and it changes the page's origin.

## Consequences

The page is fast on plain http. The app now contains a small HTTP and WebSocket forwarder that must be right: it is covered by unit tests (`SkyCtlTests`, the rewriter, the secret, the split of requests, the upgrade). The traffic between phone and box is still unencrypted on a home network; the relay does not change that. iOS closes the listener in the background, so the app checks it on return. The speed-up in the app on a real iPhone is unmeasured (issue #4); if Apple changes the rule, the relay can go away without touching anything else. Open: how the box's fleet features behave with the page's origin `http://127.0.0.1:<port>` (review item 4 of issue #1, to verify).
