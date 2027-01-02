# Working on SkyCtl for iPhone and iPad (for coding agents and new contributors)

A thin SwiftUI shell around the web app that a SkyCtl box serves. It finds boxes (Bonjour, QR code, typed address), remembers them, and opens the box's page in a `WKWebView`, with a loopback relay in front of plain-http boxes. Read [README.md](README.md) and the [ADRs](docs/adr/README.md) first; [docs/development.md](docs/development.md) covers build, test and layout, and [docs/releasing.md](docs/releasing.md) covers releases. SkyCtl itself (the box, its API and web app) is [skyctl](https://github.com/skyctl-space/skyctl): its `AGENTS.md` and `docs/adr/` are the style this repository follows.

**The name is SkyCtl** in prose and on screen, never "Skyctl"; `skyctl` for paths and commands. It was called RustFlare up to 0.24; do not use that name here.

## Build and test

Needs a Mac with Xcode 27.2 and the iOS 27.2 simulator. Everything below runs without a box, an account or a device.

```sh
xcodebuild -project SkyCtl.xcodeproj -scheme SkyCtl \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO test
```

CI (`.github/workflows/ci.yml`) runs exactly this on the `xcode-27` runner (macOS 27, `DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer`); the job `CI passed` is the one name for it. A docs-only pull request may not start the build: that is fine. A change is not done until CI passes. The build folder `build/` is ignored.

The hand-written `SkyCtl.xcodeproj/project.pbxproj` (one line per object, fixed ids such as `B000...`) is edited by hand or by Xcode; keep diffs small and make sure it still builds after adding a file.

## Rules that are easy to break

- **Keep the app a shell** ([ADR 0001](docs/adr/0001-a-thin-shell-around-the-boxs-web-app.md)). A control, a setting or a screen about the camera, mount, recording or the sky belongs in the box's web app in skyctl, never here. Native code is for finding, remembering, opening, downloads, the scanner, the relay, the start screen for someone with no box, and the opt-in news feed (ADR 0012).
- **Never commit signing material or team ids**: no `.p12`, `.p8`, `.mobileprovision`, certificate, API key, keychain, `DEVELOPMENT_TEAM`, or Apple ID in any file, log, issue or pull request. The release secrets live only in the repository's Actions secrets ([docs/releasing.md](docs/releasing.md)). To run on a device, set your team in Xcode locally; do not commit the change (a git-ignored `Local.xcconfig` is the way to keep it apart if the project gets one; there is none yet).
- **The bundle id `space.skyctl.app` never changes** ([ADR 0008](docs/adr/0008-the-app-id-is-space-skyctl-app-for-good.md)); the tests use `space.skyctl.app.tests`. Releases are manual signing with no fastlane ([ADR 0009](docs/adr/0009-testflight-by-manual-signing-no-fastlane.md)); a build number (the workflow run number) only grows.
- **Privacy** (https://skyctl.app/privacy/): the app sends nothing anywhere but to the box the person chose. No analytics, no crash reporters, no advertising, no tracking, no third-party SDKs or packages, and no calls to any server of ours except one: the opt-in news feed ([ADR 0012](docs/adr/0012-an-opt-in-news-feed-from-skyctl-app.md)), a plain GET of `https://skyctl.app/news.json` with no cookies or identifiers, at most once a day, and only after the person said yes to the question at first launch. Never fetch it before that yes, never add anything to the request, and never show its text as HTML. If a change reads another privacy-relevant API, update `SkyCtl/PrivacyInfo.xcprivacy` and the permission texts in `SkyCtl-Info.plist` in the same change, and say so in the pull request.
- **ATS and plain http** ([ADR 0006](docs/adr/0006-plain-http-only-on-private-networks-and-the-ats-exceptions.md)): never add `NSAllowsArbitraryLoads`. Plain http is accepted only for private-network hosts, enforced in `BoxAddress.parse` first and by ATS exceptions second; widen neither without an ADR. The Spike project's looser settings are never to be archived or shipped.
- **The relay is security-relevant** ([ADR 0002](docs/adr/0002-loopback-relay-for-plain-http-boxes.md)): every connection must carry the per-session cookie secret; `Host` and the page's `Origin` are rewritten to the box's; an upgrade goes raw only after a `101`. Change `Relay.swift` or `RequestRewriter.swift` only with a test in `SkyCtlTests/CoreTests.swift`. The relay keeps the port it had per address, because the port is part of the page's origin.
- **Outside links open only after a tap or a question** ([ADR 0007](docs/adr/0007-outside-links-open-only-on-a-tap-or-after-a-question.md)); only `http` and `https` reach `UIApplication.open`.
- **One website data store per saved address** ([ADR 0003](docs/adr/0003-per-address-website-data-stores.md)): never share a store between addresses, and never ask `allDataStoreIdentifiers` before WebKit has started (it crashes on iOS 27.2).
- **What a box, a QR code or the network says is only text to be checked**: names go through `Hello.clean`, addresses through `BoxAddress.parse`, a pairing code is used once and never stored, logged or shown again. `boxes.json` holds no password, key or pairing code. One unreadable box must not take the others with it.
- **Phones are not locked to landscape** ([ADR 0010](docs/adr/0010-phones-are-not-locked-to-landscape.md)); do not add an orientation lock.
- **Strings the person reads** use `String(localized:)` or `LocalizedStringKey`, never a sentence built from pieces; a string in `Text(someString)` is shown verbatim.
- **Do not commit** screenshots or logs that show a real device name, a host name of a real box, a Tailscale name, an address or a token. Use `skybox` as the box name in examples.
- A new cross-cutting decision gets an ADR in `docs/adr/` (copy `template.md`; never rewrite an accepted one, supersede it). A behaviour a tester sees goes in the README.

## Testing against a box without hardware

Run skyctl's server on simulators on your computer and add its address in the simulator:

```sh
# in a clone of https://github.com/skyctl-space/skyctl (see its docs/project/development.md)
cargo build --release -p skyctl-server
./target/release/skyctl-server --bind 0.0.0.0:8080 --data-dir ./data-sim --config-file ./data-sim.config.json
```

The default build uses the camera, mount, focuser and wheel simulators. In the iOS simulator add the computer's local name or IP address (for example `mycomputer.local:8080`): the app refuses `localhost` and `127.0.0.1` on purpose, because a box is never the phone itself. A SkyCtl on a computer does not announce itself, so discovery is not exercised this way; the unit tests cover it with a fake probe. Stop the server when you are done (by its process id). Say "tested on simulators only" when that is all you did.

## Related repositories

- [skyctl](https://github.com/skyctl-space/skyctl): the box, its API (`docs/reference/api.md`) and the web app the apps show. Decisions about remote access and security are its ADRs 0064 to 0070.
- [skyctl-android](https://github.com/skyctl-space/skyctl-android): the Android twin. The two apps share their design (address rules, ranking, the box file) and should stay alike; a change to one says whether the other needs it.
- [skyctl.app](https://skyctl.app): the landing page and the [privacy page](https://skyctl.app/privacy/).

## Picking up work

Open issues are the backlog. Issue #1 is the review of the first version: items that are not yet fixed are listed there. Say what you could not test; "simulators only" is a normal statement.
