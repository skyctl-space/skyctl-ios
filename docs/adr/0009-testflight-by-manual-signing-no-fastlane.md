# 0009. Betas go to TestFlight, signed by hand in CI, with no fastlane

- Status: Accepted
- Date: 2026-12-29 (pull request #3; the TestFlight link decided 2027-01-02)

## Context

The iPhone beta must reach testers without the App Store review of a full release, and without anyone building the app on their own Mac. The release build needs the developer account's signing, which must stay out of the repository.

## Decision

A pushed tag `vX.Y.Z`, `vX.Y.Z-beta.N` or `vX.Y.Z-rc.N` on a commit on `main` runs `.github/workflows/release.yml` on the `xcode-27` runner: it imports a distribution certificate and a provisioning profile from repository secrets into a temporary keychain, archives with manual signing, exports the IPA, uploads it with `xcrun altool` and an App Store Connect API key, and creates a GitHub release with notes only. The marketing version is the tag; the build number is the workflow run number. Testers join through a **public TestFlight link** (decided 2027-01-02); no binary is published on GitHub. Fastlane is not used. Pull requests run `ci.yml` only: a simulator build and unit tests, no signing, no secrets, also from forks.

## Alternatives considered

- Automatic signing with the API key (`-allowProvisioningUpdates`): no certificate secrets, but it needs the Admin role and creates cloud-managed certificates on a runner nobody can inspect.
- fastlane: Ruby, a Gemfile and a layer of its own for three commands.
- An IPA on GitHub releases (ad hoc): needs every tester's device registered.

## Consequences

More steps once (certificate, profile, API key; `docs/releasing.md`), then repeatable. The profile and certificate expire yearly and the secret must be replaced. If Apple retires `altool`, `xcodebuild -exportArchive` with `destination: upload` or Transporter replace it. The release job fails by name if a secret is missing, and the keychain, the profile and the key are deleted at the end.
