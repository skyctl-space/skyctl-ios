# SkyCtl for iPhone and iPad

The iPhone and iPad app for [SkyCtl](https://github.com/skyctl-space/skyctl): it finds your SkyCtl box on the network, remembers it, and opens the box's own web page full screen. iOS and iPadOS 17 or later. The Android twin is [skyctl-android](https://github.com/skyctl-space/skyctl-android).

## What SkyCtl is

SkyCtl is a server for a Raspberry Pi or a small Linux computer (a "box") that sits by your telescope. It runs the camera and the mount, tracks and guides the Sun, Moon or a planet, records raw video and stacks it, and serves a web page with every control. You drive it from a phone, a tablet or a laptop. More at [skyctl.app](https://skyctl.app) and in the [main repository](https://github.com/skyctl-space/skyctl).

## What this app is, and what it is not

- It **needs a SkyCtl box**. On its own it does nothing useful.
- It is **not** the camera or the mount software. Every control, every picture and every setting comes from the box's web page; this app is only the frame around it.
- It does three things the browser does badly: it **finds boxes** on your network, it **remembers** them (every address of the same box, so it still works away from home), and it keeps the page **fast** (see [why there is a relay](#why-the-app-has-a-relay)).
- Because it shows the box's page, **the app does not change when SkyCtl does**. New features arrive with the box's software, not with an app update.

```mermaid
flowchart LR
  P["iPhone or iPad<br/>this app"] -- "Wi-Fi, hotspot or Tailscale" --> B["SkyCtl box<br/>Raspberry Pi or Linux computer<br/>serves the web page"]
  B -- "USB, serial or Bluetooth" --> C["Camera"]
  B -- "USB, serial or Bluetooth" --> M["Mount"]
```

## Install the beta

The app is a **public beta on TestFlight**, Apple's beta programme (iOS or iPadOS 17 or later): install Apple's free *TestFlight* app from the App Store, open the public beta link, then tap *Install*. The link will be here and on [skyctl.app/install](https://skyctl.app/install/#apps); until Apple has reviewed the first public beta they say "coming soon". TestFlight updates the app by itself. You need a running SkyCtl box: the app does nothing alone. How to connect to it and what differs from a browser: [The remote control apps](https://skyctl.app/skyctl/manual/guide/remote-control-apps/) in the manual.

An Android beta (a signed APK) is in [skyctl-android](https://github.com/skyctl-space/skyctl-android/releases).

## The start screen

With no box saved, the app opens on a start screen: what the app is, three steps (get a SkyCtl box, join its Wi-Fi or hotspot, open it here) and a button to [the install page](https://skyctl.app/install/), with the search for boxes on the network below them (on an iPad the steps fill the right-hand column). Until the news question is answered, its card is the first thing on the list. Once a box is saved, the list is as before; *Getting started* in the menu (the ⋯ button) shows the steps again. The same menu has the *Show SkyCtl news* switch and a link to the privacy page. All of the app's own texts are in English, Spanish and French (`SkyCtl/Localizable.xcstrings`); it follows the device's language.

## How the app finds and keeps boxes

- **Nearby boxes** announce themselves on the local network with Bonjour (mDNS, service `_skyctl._tcp`). The app lists them. iOS asks once for permission to use the local network. SkyCtl on a Mac or Windows computer does not announce itself: add it with one of the ways below.
- **A QR code** from the box's screen (the camera is used only to read it).
- **A typed address**: a name (`skybox.local`), an IP address, a Tailscale name (`...ts.net`) or a Secure address. For Tailscale the Tailscale app must be connected on the phone.
- The app asks the box who it is (`GET /api/hello`) before it saves anything, and remembers **every address** of a box. It asks them all at once and opens the best that answers: Secure address, local name, local IP, then Tailscale.

**What is stored on the phone:** one small file, `boxes.json`, with each box's name, id and addresses. No password, key or pairing code is ever in it. Each address has its own website-data store (cookies, sign-in, the page's settings), so a sign-in never moves from one address to another; "Forget this box" removes them. Downloads go to the app's Documents folder (visible in the Files app).

## Privacy

The app sends nothing anywhere but to the box you chose, with one exception you choose yourself: **SkyCtl news**. The first time you open the app it asks whether to show news; if you say yes, it fetches one small file, `https://skyctl.app/news.json`, at most once a day and when you pull the list down, with no cookies and nothing about you, your device or your boxes ([ADR 0012](docs/adr/0012-an-opt-in-news-feed-from-skyctl-app.md)). Switch it off in the list's menu; the copy is then deleted. There is no analytics, no advertising, no tracking and no third-party code (`PrivacyInfo.xcprivacy` declares no tracking and no collected data). The camera is used to read a QR code; the local network to find your box; your location only if you ask the box to use the device's location. See [skyctl.app/privacy](https://skyctl.app/privacy/).

## Why the app has a relay

Since iOS 27 a page loaded over plain http runs its JavaScript several times slower (measured 6 to 12 times on the simulator), unless it comes from the device itself. A box on your own network speaks plain http, so the app serves it at `127.0.0.1` and passes the bytes on (`SkyCtl/Core/Relay.swift`). Every request must carry a random per-session secret (a cookie only the app's web view has), so another app on the phone cannot use the relay to reach the box. Addresses that are already https (Tailscale, Secure address) go straight to the web view. The reasoning is in [ADR 0002](docs/adr/0002-loopback-relay-for-plain-http-boxes.md).

## Build and test

Needs a Mac with Xcode 27.2 (the iOS 27.2 simulator). No account is needed for the simulator.

```sh
xcodebuild -project SkyCtl.xcodeproj -scheme SkyCtl \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO test
```

To run it, open `SkyCtl.xcodeproj` in Xcode and press Run. To try it without hardware, run SkyCtl's server on simulators on your computer and add its address in the app: see [AGENTS.md](AGENTS.md#testing-against-a-box-without-hardware).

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

## Releases

A release is a pushed tag `vX.Y.Z`, `vX.Y.Z-beta.N` or `vX.Y.Z-rc.N` on a commit that is on `main`. `.github/workflows/release.yml` archives the app, signs it with the App Store distribution certificate (manual signing, no fastlane), uploads it to App Store Connect, and creates a GitHub release with notes only. The build appears in **TestFlight** after Apple has processed it. No binary is published on GitHub. The steps and secrets are in [docs/releasing.md](docs/releasing.md).

## Contributing

Issues and pull requests are welcome. Read [AGENTS.md](AGENTS.md) first (it is written for coding agents and is just as good for people) and the [ADRs](docs/adr/README.md): the app is deliberately a thin shell, so a feature usually belongs in the box's web app in [skyctl](https://github.com/skyctl-space/skyctl), not here. Say what you tested: "simulators only" is a normal statement. Never commit signing material, team ids or anything private.

## Licence

MIT, like the rest of SkyCtl: see [LICENSE](LICENSE).
