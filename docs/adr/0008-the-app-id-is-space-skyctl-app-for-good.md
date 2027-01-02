# 0008. The app id is `space.skyctl.app`, and it never changes

- Status: Accepted
- Date: 2026-12-29 (pull request #6; reconstructed on 2027-01-02)

## Context

The first builds used a placeholder id. The bundle id is tied to the developer account and to the App Store Connect record, and changing it later makes a different app with its own reviews, TestFlight testers and data.

## Decision

The bundle id is `space.skyctl.app` (`space.skyctl.app.tests` for the tests). A phone takes the id change for a new app, so the old test app stays beside the new one with its own boxes. It is never changed again. Android uses the same application id.

## Consequences

`docs/releasing.md` and the release workflow check that the provisioning profile is for this id. The app's display name is "SkyCtl".
