# 0005. Remember every address of a box and open the best that answers

- Status: Accepted
- Date: 2026-12-29 (reconstructed from the code on 2027-01-02)

## Context

The same box can be reached as `skybox.local` at home, by its IP address on its own hotspot, and by a Tailscale name from anywhere. The better addresses (https) are also the ones that keep the page fast and the sign-in safe.

## Decision

A saved box holds a list of addresses. `Connector.connect` asks all of them at once and takes the best one that answers, in the order Secure address, local name, local IP, Tailscale, other; a better address that is still silent gets 1.2 s more once another has answered. After the page has opened and the person is an admin, the app asks the box for its remote addresses (`/api/remote`, `/api/secure-address`) and offers to remember a Secure or Tailscale address; a "No" is kept per address. The app writes the file `boxes.json` (versioned; one unreadable box does not take the others; a damaged file is set aside, not deleted).

## Alternatives considered

- One address per box: does not work away from home.
- Try addresses one after another: slow when the first is a name that is not reachable.

## Consequences

Tapping a box is quick wherever the person is. An address that answers with another box id is refused, and the failure is shown. No password or pairing code is in the file.
