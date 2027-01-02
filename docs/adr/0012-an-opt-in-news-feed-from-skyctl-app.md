# 0012. An opt-in news feed from skyctl.app

- Status: Accepted (2027-01-02, the owner's decision)
- Date: 2027-01-02
- Supersedes: for this one case only, the privacy rule in AGENTS.md that the app makes "no calls to any server of ours". Everything else in that rule stays.
- Related: skyctl [ADR 0104](https://github.com/skyctl-space/skyctl/blob/main/docs/adr/0104-the-apps-opt-in-news-feed-is-one-static-file-on-skyctl-app.md) (the file and its schema), skyctl-android ADR 0012 (the same decision for Android)

## Context

Someone who installs the app from the App Store and has no box sees an empty list. The owner wants a start screen that explains what the app is, and one place for project news (a release, a new beta) instead of each box telling it. The app has so far sent nothing anywhere but to the boxes the person chose, and Apple's privacy label says no data is collected. News must not change that, and the text comes from the internet.

## Decision

1. **Asked once, never on by default.** The list shows a card, "Show SkyCtl news here?", saying that the app will fetch a small news file from skyctl.app and that nothing about the person or their boxes is sent, with *Yes, show news* and *No thanks*. Until the answer is yes, nothing is fetched. The answer is kept in `UserDefaults` (`news.choice`) and changed in the list's menu (*Show SkyCtl news*). Switching it off deletes the cached copy and the time of the last fetch.
2. **One file, one plain GET:** `https://skyctl.app/news.json`, in an ephemeral `URLSession` with no cookie store and no cache, `httpShouldHandleCookies` false, no query, no body, and the User-Agent `SkyCtl-iOS/<version>` (no device or box identifier). `NewsFeed.request` and `NewsFeed.session`, tested in `NewsTests`.
3. **At most once a day** (an attempt counts, answered or not), when the app comes to the front, or when the person pulls the list down. The last good copy is kept in the Caches folder and shown at the next start.
4. **The file is only text to be checked** (`NewsFeed.parse`): version 1 only, at most 256 KiB and 20 items, an item with a bad id, date or title, or a link that is not https on `skyctl.app`, `skyctl.space` or `github.com` is dropped, titles and summaries are cut to one line of 80 and 280 characters, and an item whose `min_app_version` is newer than the app is skipped. It is shown with `Text(verbatim:)`, never as HTML or Markdown.
5. **A tap opens the item's link in the browser** (ADR 0007: only on a tap, only https).
6. **The news appears as a section of the list** ("SkyCtl news"), below the boxes, on the start screen and once boxes are saved.

## Alternatives considered

- On by default with a way to switch it off: the owner wants it asked, and Apple's reviewers and the privacy page are simpler with an explicit yes.
- A sheet at first launch: it would sit on top of the first thing a new user needs (the steps to find a box); a card in the list asks without blocking.
- Fetch news from each box: needs a box, and repeats the same news per box.

## Consequences

A person who says yes makes one request a day to GitHub Pages (through Cloudflare), which sees the IP address and the User-Agent, like any web request. Nothing is collected by the project, so the App Store privacy label stays "Data Not Collected"; `PrivacyInfo.xcprivacy` needs no change (the `UserDefaults` reason CA92.1 is already declared, no new required-reason API is used). The privacy page (skyctl.app/privacy/) says what is fetched and when. The news text can change without an app update, but only as plain text and links to three hosts.
