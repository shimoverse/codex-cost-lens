# Releasing Cost Lens for Mac

Pull requests to `main` and pushes to `main` run the documentation and app tests, render sample screens and check a temporary installer on an Apple silicon Mac. Pull requests skip signing and publishing. A release requires a version tag. Downloading an update is manual.

## Configure signing once

Use an [Apple Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) and a team App Store Connect API key authorized for [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). The certificate's developer or organization name and team ID are visible in the signed app. Check the identity before publishing.

Add these [repository secrets](https://github.com/shimoverse/codex-cost-lens/settings/secrets/actions) in GitHub. Keep the private files outside the project. Never paste them into chat, issue reports or commits.

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Base64 of the password-protected .p12 export containing the certificate and private key |
| `DEVELOPER_ID_P12_PASSWORD` | Password for that export |
| `APPLE_KEY_BASE64` | Base64 of the team's private .p8 key |
| `APPLE_KEY_ID` | App Store Connect key ID |
| `APPLE_ISSUER_ID` | App Store Connect issuer ID |

On a trusted Mac, `base64 -i /path/to/file | pbcopy` copies the encoded contents for a file secret. Clear the clipboard after saving. Base64 is reversible. [GitHub signing guide](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications).

## Publish

1. Set the version and increment the build number in `Info.plist`. Merge to `main` and check that [Mac build and release](https://github.com/shimoverse/codex-cost-lens/actions/workflows/mac-release.yml) passed for the intended commit.
2. Push a matching tag, for example `git tag v0.5.2 <tested-commit>` and `git push origin v0.5.2`. The tag must point to a commit on the history of `main`.
3. The workflow signs the app and disk image, waits for Apple to accept the submission, attaches the ticket, then checks the mounted app and the disk image with Gatekeeper. It publishes `Cost-Lens.dmg` and its SHA-256 checksum. After checking both public downloads it enables the [latest release link](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases) in the main README.

If signing fails, correct the configuration and choose **Run workflow** on `main` with the existing version tag. Leave the tag blank for a test with no release. If publishing alone failed, retry just the failed job while the verified files are available. Published files are never overwritten. Use a new version for changed code.

## Local checks

Use the [source build prerequisites](../README.md#build-from-source) plus Python 3 with venv and pip. Packaging installs pinned tools in a temporary environment.

```sh
bash test.sh
bash preview.sh
bash packaging/package.sh preview
bash packaging/verify.sh .build/dist/Cost-Lens-preview.dmg preview
```

The preview uses a local signature. macOS may block a downloaded copy. Keep it private.

To test signing on a configured Mac, set `SIGN_ID` to the Developer ID Application identity and `NOTARY_PROFILE` to a saved notarytool keychain profile. Run `bash packaging/package.sh release`. This submits the disk image to Apple and writes verified files under `.build/dist` without publishing to GitHub.
