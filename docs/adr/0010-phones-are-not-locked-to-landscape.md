# 0010. Phones are not locked to landscape

- Status: Accepted
- Date: 2026-12-29 (the owner's decision, recorded in issue #1; reconstructed on 2027-01-02)

## Context

A layout study of the box's web app on phones (skyctl issue #1263) asked whether the native apps should lock a phone to landscape, since the picture fares best there. The app's own top bar would take about a third of the height in landscape.

## Decision

Phones are not locked to landscape. The web app works in both orientations and a redesigned landscape layout is planned there. The app declares portrait and both landscapes on iPhone and all four on iPad. In landscape the iPhone shows no top bar: back and the menu sit beside the camera, and the Tailscale question is a banner that goes away by itself after 12 seconds (pull request #7). Later, an opt-in "Keep this phone in landscape" may be offered, for phones only, never iPad, through `supportedInterfaceOrientationsFor` and `requestGeometryUpdate`; nothing of it is built.

## Consequences

The web view gets the full safe area in landscape and the page reads `env(safe-area-inset-*)`. Seen on a Pro Max on its side with the list of boxes open: the page is too narrow and some header buttons overlap (issue #1, open).
