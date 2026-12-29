# Releasing the iPhone and iPad app

TestFlight is the beta channel. No binary is published on GitHub.

## What a tag does

Push a tag on a commit that is on `main`:

```sh
git tag v0.1.0-beta.1 && git push origin v0.1.0-beta.1
```

`.github/workflows/release.yml` (macOS runner) then archives the app, signs it with the App Store
distribution certificate, exports the IPA, uploads it to App Store Connect with `xcrun altool` and the API key,
and creates a GitHub release (a pre-release for `-beta.N` and `-rc.N`) with notes only. The build appears in
TestFlight after Apple has processed it, usually within 30 minutes; add testers there (internal testers see
it at once, external testers after Apple's beta review).

- Marketing version: the tag's `X.Y.Z`. Build number: the workflow run number (always growing, which App Store
  Connect requires).
- Any tag that is not `vX.Y.Z`, `vX.Y.Z-beta.N` or `vX.Y.Z-rc.N` fails. A missing secret fails the job with its
  name before anything is built.
- Pull requests (also from forks) run `ci.yml` only: build and unit tests on a simulator, no signing, no secrets.
- The job has a timeout, and the temporary keychain, the profile and the API key file are deleted at the end.

## Why manual signing, and altool

Automatic signing with the API key (`-allowProvisioningUpdates`) would need no certificate or profile secrets,
but it needs the key to have the Admin role and creates cloud-managed certificates on a runner nobody can
inspect. Manual signing with a certificate and a profile you made yourself is more steps once, then repeatable
and independent of Apple's cloud signing. The upload uses `xcrun altool --upload-app` with the API key (no Apple
ID password, no two-factor prompt); if Apple retires it, `xcodebuild -exportArchive` with
`destination: upload` or the Transporter app's `iTMSTransporter` are the replacements. Fastlane is not used: it
would add Ruby, a Gemfile and a layer of its own for three commands.

## The secrets

Settings, Secrets and variables, Actions, repository secrets:

| Secret | What it is |
|---|---|
| `APPSTORE_API_KEY_ID` | the App Store Connect API key's Key ID |
| `APPSTORE_API_ISSUER_ID` | the Issuer ID shown above the key list |
| `APPSTORE_API_PRIVATE_KEY` | the contents of the `AuthKey_<id>.p8` file, header and footer lines included |
| `IOS_DIST_CERT_P12_BASE64` | the Apple Distribution certificate with its private key, exported as `.p12`, as one line of base64 |
| `IOS_DIST_CERT_PASSWORD` | the password chosen when exporting the `.p12` |
| `IOS_PROVISION_PROFILE_BASE64` | the App Store distribution provisioning profile, as one line of base64 |

How to create each (the Apple Developer account holder does this):

1. **App record.** In App Store Connect, My Apps, add an app with the bundle id `local.skyctl.mobile` (register
   the identifier first under Certificates, Identifiers & Profiles, Identifiers). Changing the bundle id later
   makes a different app.
2. **API key.** App Store Connect, Users and Access, Integrations, App Store Connect API, generate a key with the
   **App Manager** role. Note the Key ID and the Issuer ID, download the `.p8` once (Apple will not show it
   again). `pbcopy < AuthKey_XXXX.p8`.
3. **Distribution certificate.** Keychain Access, Certificate Assistant, Request a Certificate from a Certificate
   Authority (saved to disk). In Certificates, create an **Apple Distribution** certificate with that request and
   install the downloaded `.cer`. In Keychain Access, export the certificate with its private key as `.p12` with
   a password. `base64 -i dist.p12 | tr -d '\n' | pbcopy`.
4. **Profile.** Profiles, new, **App Store Connect** distribution, for the app id and that certificate. Download
   it. `base64 -i SkyCtl_AppStore.mobileprovision | tr -d '\n' | pbcopy`. It expires after a year, and when the
   certificate does: renew and replace the secret.

The `.p8` and `.p12` are never committed. Keep a backup of both outside the repository.
