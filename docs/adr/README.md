# Architecture Decision Records

Decisions that shape the SkyCtl iPhone and iPad app, in the short form of [skyctl's ADRs](https://github.com/skyctl-space/skyctl/tree/main/docs/adr) (context, decision, alternatives, consequences, date). Add a record by copying `template.md` to the next number. Never rewrite an accepted record: supersede it with a new one and link both ways.

**The first records were written on 2027-01-02 from the code, the git history, the pull requests and issue #1, for decisions taken on 2026-12-29 and after.** Each says so in its date line. The decisions that belong to SkyCtl as a whole (the box's API, its remote access, the web app) are in the main repository.

| # | Title | Status |
|---|-------|--------|
| [0001](0001-a-thin-shell-around-the-boxs-web-app.md) | A thin shell around the box's web app | Accepted |
| [0002](0002-loopback-relay-for-plain-http-boxes.md) | A loopback relay for boxes that speak plain http | Accepted |
| [0003](0003-per-address-website-data-stores.md) | One website data store per saved address | Accepted |
| [0004](0004-finding-and-adding-boxes-bonjour-qr-typed.md) | Finding and adding boxes: Bonjour, a QR code, or typing | Accepted |
| [0005](0005-remember-every-address-and-open-the-best-that-answers.md) | Remember every address of a box and open the best that answers | Accepted |
| [0006](0006-plain-http-only-on-private-networks-and-the-ats-exceptions.md) | Plain http only to private networks, in code, with ATS exceptions to match | Accepted |
| [0007](0007-outside-links-open-only-on-a-tap-or-after-a-question.md) | Outside links open only on a tap, or after a question | Accepted |
| [0008](0008-the-app-id-is-space-skyctl-app-for-good.md) | The app id is `space.skyctl.app`, and it never changes | Accepted |
| [0009](0009-testflight-by-manual-signing-no-fastlane.md) | Betas go to TestFlight, signed by hand in CI, with no fastlane | Accepted |
| [0010](0010-phones-are-not-locked-to-landscape.md) | Phones are not locked to landscape | Accepted |
| [0011](0011-licence-mit.md) | MIT licence, like the rest of SkyCtl | Accepted |
| [0012](0012-a-link-to-another-box-opens-in-the-app.md) | A link to another box opens in the app, and an address keeps its port | Proposed |
| [0013](0013-the-page-sends-nothing-while-the-relays-door-may-be-closed.md) | The page sends nothing while the relay's door may be closed | Accepted |
| [0014](0014-downloads-in-a-folder-per-box-out-of-the-backup.md) | Downloads go in a folder per box, out of the backup | Accepted |
