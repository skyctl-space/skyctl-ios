# 0001. A thin shell around the box's web app

- Status: Accepted
- Date: 2026-12-29 (reconstructed from the code on 2027-01-02; decided with the first version)

## Context

SkyCtl's controls, pictures and settings live in a web app that the box serves (skyctl, `web/`). It is translated, tested in a browser and changes with every release of the box. A native app could reimplement it, or it could only show it. The team is small, the box's software updates far more often than an app store review allows, and the web app already works on phones.

## Decision

The app is a shell. It finds boxes, remembers them, checks who answers, and opens the box's page in a `WKWebView`. It has no native version of any SkyCtl control. It tells the page it is shown in the app through the user agent (`SkyCtlApp/<version>`), and it does the few things a web view cannot do alone: discovery, the QR scanner, downloads, the relay (0002), per-address storage (0003), and leaving for the browser only when asked (0006).

## Alternatives considered

- A native reimplementation of the controls: two more code bases to keep in step with the box, and an app update for every box feature.
- Only "Add to Home Screen" from Safari: no discovery, no remembered addresses, no relay, and iOS gives a Home Screen page its own storage. It stays a supported way (skyctl's phone-setup guide).

## Consequences

The app does not change when SkyCtl does, and a box's new features work the day the box is updated. A feature request about a control goes to skyctl, not here. The app must keep working with boxes of different versions, so it asks the box only for `GET /api/hello` (and, for an admin, two read-only routes that name its remote addresses) and reads nothing else. The price is that whatever the page cannot do in a web view (for example saving a file the page builds itself) needs a small native bridge, added only when a feature needs it.
