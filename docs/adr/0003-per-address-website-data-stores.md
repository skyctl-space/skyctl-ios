# 0003. One website data store per saved address

- Status: Accepted
- Date: 2026-12-29 (reconstructed from the code on 2027-01-02)

## Context

The page keeps its sign-in cookie and its settings in the web view's storage, per origin. One box has several addresses (local name, Tailscale, Secure address) and the network can put a different machine at an address later (a new DHCP lease). If all addresses shared one store, a session given to one address could be sent to another, and "Forget this box" could not remove what it had saved.

## Decision

Every saved address has a UUID and its own `WKWebsiteDataStore(forIdentifier:)` (`BoxSession.open`, `SavedAddress.id`). Forgetting a box or an address removes its stores (`WebStorage.erase`, which retries because a store a web view still holds cannot be removed); at the next start `WebStorage.sweep` removes the stores no saved address uses, but only when the box file was read whole.

## Alternatives considered

- One shared default store: the sign-in follows the person between addresses, but a cookie could reach a machine that is not the box.
- Clearing the store on every visit: the person would sign in every time.

## Consequences

A sign-in is per address: the same person on the same box signs in again when the box is opened by another address. In return nothing crosses. `WKWebsiteDataStore(forIdentifier:)` needs iOS 17, which is the app's minimum. `allDataStoreIdentifiers` must not be asked before WebKit has started (it crashed on iOS 27.2), so the sweep touches `.default()` first.
