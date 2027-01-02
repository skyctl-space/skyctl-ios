# Development

For people who build or change the app. The short version is in [AGENTS.md](../AGENTS.md); the decisions are in the [ADRs](adr/README.md); releases are in [releasing.md](releasing.md).

## Build and test

Needs a Mac with Xcode 27.2 (the iOS 27.2 simulator). No account is needed for the simulator.

```sh
xcodebuild -project SkyCtl.xcodeproj -scheme SkyCtl \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO test
```

To run it, open `SkyCtl.xcodeproj` in Xcode and press Run. To try it without hardware, run SkyCtl's server on simulators on your computer and add its address in the app: see [AGENTS.md](../AGENTS.md#testing-against-a-box-without-hardware).

CI (`.github/workflows/ci.yml`) runs the same test command on GitHub's `xcode-27` runner (macOS 27, Xcode 27.2, iOS 27.2 simulator), with no signing, on every push to main and every pull request. The job `CI passed` is the one name for it.

Status: works on a real iPhone (16 Pro Max) and in the iPhone and iPad simulators. Not tried yet: a real iPad, iOS 17, scanning a QR code with a real box, downloads and signing in with a password.

## Project layout

```
SkyCtl.xcodeproj        the app
SkyCtl/
  SkyCtlApp.swift       entry point
  Core/                 logic, no views: BoxAddress (checks and ranks addresses), BoxFinder (Bonjour),
                        Connector (asks all addresses, takes the best), BoxStore (boxes.json),
                        BoxSession (one open box: web view, downloads, outside links),
                        Relay and RequestRewriter (the loopback door), WebStorage (per-address data)
  Screens/              SwiftUI: HomeView (list), AddBoxView (type or scan), BoxView (the open box)
  PrivacyInfo.xcprivacy, Assets.xcassets
SkyCtlTests/            unit tests (addresses, connecting, the store, the relay, navigation)
Spike.xcodeproj, Spike/ a small test app that measures how fast the page's JavaScript runs; never shipped
docs/adr/               the decisions behind the code
docs/releasing.md       how a tag becomes a TestFlight build, and the secrets it needs
```
