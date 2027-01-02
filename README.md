# SkyCtl for iPhone and iPad

A native shell around the web interface that a [SkyCtl](https://github.com/skyctl-space/skyctl) box serves: it finds boxes on the network, remembers them, also by their Tailscale address, and opens their page. iOS and iPadOS 17 or later. The Android app is in [skyctl-android](https://github.com/skyctl-space/skyctl-android).

- `SkyCtl.xcodeproj`: the app. `SkyCtl/Core` is the logic, `SkyCtl/Screens` the views, `SkyCtlTests` the unit tests.
- `Spike.xcodeproj`: a small test app that measures how fast the page's code runs (`Spike/probe.js`).

Run the tests:

```sh
xcodebuild -project SkyCtl.xcodeproj -scheme SkyCtl -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -derivedDataPath build test
```

CI (`.github/workflows/ci.yml`) runs the same command on GitHub's `xcode-27` runner (macOS 27, Xcode 27.2, iOS 27.2 simulator) with `CODE_SIGNING_ALLOWED=NO`, on every push to main and every pull request; the job `CI passed` is the one name for it. There is no signing and no release yet (App Store and TestFlight come later).

## Status

Works on a real iPhone (16 Pro Max) and in the iPhone and iPad simulators (iOS 27.2). Not tried yet: a real iPad, iOS 17, scanning a QR code, downloads and signing in with a password.

## Why the app has a relay

Since iOS 27 a page loaded over plain http runs its JavaScript several times slower, unless it comes from the device itself. The app therefore serves a plain-http box at `127.0.0.1` and passes everything on (`SkyCtl/Core/Relay.swift`). Every request must carry a secret that only the app's web view has, so another app on the phone cannot use it to reach the box.

## Licence

MIT, like the rest of SkyCtl: see [LICENSE](LICENSE).
