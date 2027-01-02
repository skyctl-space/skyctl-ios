# 0007. Outside links open only on a tap, or after a question

- Status: Accepted
- Date: 2026-12-29 (the rule was added after the independent review, commit `b0703ee`; reconstructed on 2027-01-02)

## Context

A box page is plain http on a home network. Anything injected on a shared Wi-Fi, or any cross-origin frame, could make the phone open Safari on a site of its choice without a tap.

## Decision

`BoxSession` decides every navigation (`decidePolicyFor`): the box's own origin is allowed; a link to another site in a new window is opened in the browser through `createWebViewWith`, which WebKit asks for only after a tap; a main-frame navigation that leaves the page in the same window (a few buttons do, for the Secure address) is cancelled and the person is asked "Open <host> in your browser?"; a navigation in a subframe is cancelled; `data:` and `blob:` pass only as downloads or subframes. Only `http` and `https` ever reach `UIApplication.open`. JavaScript `alert` and `confirm` are shown by the app and never stack.

## Alternatives considered

- Open any link in the system browser at once: a script could do it without a tap.
- Block every outside link: a page's own "documentation" links would stop working.

## Consequences

The page cannot send the person away on its own. Tests cover a script that tries to leave and windows opened without a tap (`testAScriptCannotLeaveWithoutAsking`, `testWindowsAndDataPagesWithoutATapDoNothing`).
