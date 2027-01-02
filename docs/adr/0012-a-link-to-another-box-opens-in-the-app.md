# 0012. A link to another box opens in the app, and an address keeps its port

- Status: Accepted
- Date: 2027-01-02. Adds to [0002](0002-loopback-relay-for-plain-http-boxes.md) (the port) and [0007](0007-outside-links-open-only-on-a-tap-or-after-a-question.md) (the links); both stay as they are otherwise.

## Context

SkyCtl's page can watch and run several boxes (skyctl ADR 0093). Two simulated boxes, tried in this app, showed two faults:

- *Open* on another box's card is a link to that box, with the way back in it (`&home=http://127.0.0.1:<port>`). The app treated it as an outside link and offered Safari, where the way back leads nowhere: that address exists only inside the app.
- The page's keys for other boxes belong to its origin, and the relay's port is part of it. When the saved port was taken by another app, the relay took a new one and the app saved that, so the links to the other boxes were lost for good.

## Decision

- A link to a **saved** box (by a saved address, or by `127.0.0.1` with a port saved for a box) shows that box in the app, at the place the link names. After a **tap** it opens at once. With no tap (a script in the page) the app asks "Open <box name>?" first. One rule: nothing switches boxes unless the person touched it (the owner's decision, 2027-01-02).
- A tap is a link WebKit calls `linkActivated` **and** a finger lifted from the page in the last 1.5 s. `linkActivated` alone is not enough: WebKit says it for a script's `click()` too (measured on iOS 27.2). A link followed by other means (VoiceOver, a keyboard) may therefore be asked about.
- A link to a box that is **not saved** yet (a private, Tailscale or Secure address that answers `/api/hello`) opens in the app after a question, and the box is saved.
- A link to the address of the box that is open loads its page again, on its own port if that is free.
- Any other `127.0.0.1` address is never opened. Everything else is an outside link as in 0007.
- A link never carries a pairing code into the app (`BoxAddress.place`): a code is scanned by the person.
- The **first port of an address is kept for good**. If it is taken, the page runs on another port for that visit, and the saved one is tried again next time. New ports are picked from 20000 to 48999, below the range iOS hands out by itself.

## Alternatives considered

- Ask for a saved box after a tap too: one more tap each way between two telescopes, for something the person just asked for.
- Never ask for a saved box: a script could switch the telescope on the screen by itself.
- Move the page's keys to the new port: the app would have to read and copy secrets out of the page's storage, against 0003.

## Consequences

Going from one box to the other and back stays in the app. During a visit on a borrowed port the page still does not know the other boxes, and says where they are; they are back once the port is free. A script in a box's page cannot switch the app to another box or leave the app by itself; it can only wait for a tap and use that one.
