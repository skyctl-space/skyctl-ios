# 0013. The page sends nothing while the relay's door may be closed

- Status: Accepted
- Date: 2027-01-02

## Context

[ADR 0002](0002-loopback-relay-for-plain-http-boxes.md): the page comes from `http://127.0.0.1:<port>/` and the relay holds that port. iOS closes the relay's listener when the app is in the background, and another app could bind the same port before ours. The cookies of `127.0.0.1` do not know ports, so a page that sends a request on its return, before the relay is open again, could hand the relay's secret and the box's own session cookie to that other app. (Not seen in practice: found in the review of 2027-01-02.)

## Decision

- When the app goes to the background (`BoxSession.pause`), every request of the page is blocked with a content rule list (`[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]`, compiled once, added to the page's user content controller).
- On return (`BoxSession.resumed`) the relay is opened again **on its own port first**; only then is the rule list removed. If the port cannot be had (somebody else holds it), the session connects again: a new relay, a new secret, a new port, and the page loaded from there. The page never talks to a listener that is not ours.
- The door is asked, not believed: on return the app connects to it (`Relay.answers`); a listener that iOS closed can still look ready. A door that does not answer is closed and opened again on its own port.
- A page that was away for more than 10 s, or whose door was rebuilt, or that cannot fetch `/api/hello` through the relay, is loaded once again (the owner saw a dimmed page with "did not answer" notices that never went, on a real iPhone, after switching away and back).
- A first load that has not finished after 12 s is asked for again; after another 12 s the whole connection is made again; after three rounds the app says the page did not load (the owner had to go back and open the box again).
- The relay says a box is gone with a 502 (never a 503: the box's page reads a 503 of a sign-in as "the box is locked"), a JSON body whose `error` the page shows, and `X-SkyCtl-Relay: box-unreachable`. The app reads the header and shows its own banner "not answering" with Retry (`Relay.onReach`); it goes by itself when the box answers.

## Alternatives considered

- Rotate the secret on every return: the box's session cookie would still be in the same jar.
- Reload the page on every return: loses what the page holds (a drawn plan, a form), for a problem that almost never happens.
- A 503 with a header for the page: a change in skyctl would be needed, and 503 already means something there.

## Consequences

For a moment after a return the page's requests fail at once and its own reconnect logic tries again. The tests hold both halves: nothing arrives while paused, and a stranger on the port never hears from the page (`PageTests`).
