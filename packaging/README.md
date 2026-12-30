# Releasing ChatGPT Cost Lens for Mac

Keep `Cost-Lens.dmg` and the on-disk `Cost Lens.app` path stable. Older updaters require both. Finder gets the display name from `packaging/InfoPlist.strings`.

Pull requests to `main` and pushes to `main` run the documentation and app tests, render sample screens and check a temporary installer on an Apple silicon Mac. Pull requests skip signing and publishing. A release requires a version tag. See [update requirements](../docs/setup.md#update-or-uninstall) for automatic and manual updates.

## Distribute a fork

For personal use or a pull request, follow [Build from source](../README.md#build-from-source). The default build works without a backend, a GitHub token or Apple signing secrets. Use code pairing for local sync. Running the checks below does not publish a release.

For a separate public distribution, decide which services you will operate before signing a build.

| Component | What to change |
| --- | --- |
| Updates | [Updates.swift](../Updates.swift) checks the upstream GitHub release URLs, app identifier and Apple team. Use your own feed, identifier and signing team or keep automatic updates disabled as in the community build. Keep signature and notarization checks in place. Review [the updater tests](../UpdateTests.swift). |
| App identity and files | Choose distinct identifiers in `Info.plist`, `build.sh` and any helpers you ship. Check the storage paths in `SyncData.swift`, the Google session service in `CloudAuth.swift`, notification names and the reset collector’s preferences. The default community and upstream apps can read the same local usage records. |
| Google sync | To offer it, use your own Firebase project, OAuth client, rules and quota monitoring. Update the expected identifiers in packaging checks. Keep the feature off if you won’t operate that service. A client plist copied from another build would still target someone else’s project. |
| Releases and support | Review the tag workflow before pushing version tags. It expects signing and Firebase secrets for the official release. Change the project links in the app, documentation and tests to point to your release assets and support pages. Include the license notices. |

## Configure signing once

Use an [Apple Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) and a team App Store Connect API key authorized for [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). The certificate's developer or organization name and team ID are visible in the signed app. Check the identity before publishing.

In the repository you publish from, open **Settings → Secrets and variables → Actions** and add the following repository secrets. Keep the private files outside the project. Never paste them into chat, issue reports or commits.

| Secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Base64 of the password-protected .p12 export containing the certificate and private key |
| `DEVELOPER_ID_P12_PASSWORD` | Password for that export |
| `APPLE_KEY_BASE64` | Base64 of the team's private .p8 key |
| `APPLE_KEY_ID` | App Store Connect key ID |
| `APPLE_ISSUER_ID` | App Store Connect issuer ID |
| `COST_LENS_ICLOUD_PROFILE_BASE64` | Base64 of the Developer ID Mac profile for the explicit app ID and its iCloud Documents container. Used when iCloud is enabled, including builds with Analytics. |
| `COST_LENS_PROFILE_BASE64` | Only for builds that include Analytics without iCloud. Base64 of a current Developer ID Mac profile for the app and signing certificate with its own Keychain group |
| `COST_LENS_FIREBASE_PLIST_BASE64` | Base64 of the Apple client GoogleService-Info.plist from the dedicated Firebase project |

On a trusted Mac, `base64 -i /path/to/file | pbcopy` copies the encoded contents for a file secret. Clear the clipboard after saving. Base64 is reversible. [GitHub signing guide](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications).

## Sign an iCloud build

1. In Apple Developer, [register the iCloud container](https://developer.apple.com/help/account/identifiers/create-an-icloud-container/) `iCloud.local.costlens.CodexMeter` on the signing team. Enable iCloud Documents on the existing explicit Mac app ID `local.costlens.CodexMeter` and associate only that container. Forks need their own identifiers and matching changes in the app and signing checks.
2. Generate a Developer ID provisioning profile for that app and the release certificate. Verify the certificate, team, expiration and container grants with `packaging/profile.py` before storing the profile in `COST_LENS_ICLOUD_PROFILE_BASE64`. Set the repository variable `COST_LENS_ICLOUD` to `true` for iCloud releases. Keep the Analytics setting independent. A missing or incompatible profile stops signing.
3. Before publication, test a signed candidate on two clean Macs using the same test Apple Account, iCloud Drive and Codex workspace. Confirm discovery without a code, deduplication, plan updates in both directions, recovery after offline use and a restart. Change accounts and check that sharing and remote totals stop. Confirm turning off sync survives a restart and existing local, code and Google setups keep their choices. The synthetic tests use a temporary directory and cannot verify Apple's file delivery.

To test signing without a release, run **Mac build and release** on `main` with **Verify iCloud signing** checked and the release tag blank. This runs the tests, signs the installer, submits it to Apple and checks it with Gatekeeper. With the optional recipient blank the runner discards the installer. The workflow rejects a release tag in this mode.

For a private two-Mac check, supply a temporary **public** RSA certificate in `sample_recipient` (base64 DER). Keep its private key off GitHub. This replaces normal startup with [a sample-only check](ICloudCheck.swift) that skips the menu, local records, accounts in Codex and app settings. The runner keeps only an encrypted disk image for one day. Decrypt `sample.cms` locally with `openssl cms -decrypt -binary -inform DER -in sample.cms -inkey recipient.key -recip recipient.pem -out sample.dmg`. Match its SHA-256 with the signing log and verify its signature and notarization before using it.

Mount the image read-only on both Macs without installing it. Generate one fresh test ID with `uuidgen`. From the mounted volume run `"Cost Lens.app/Contents/MacOS/CostLens" "$TEST_ID" first` on one Mac, then the same command with `second` on the other. A waiting result exits with code 4. Repeat after the files transfer. Require both Macs to report three distinct requests and the shared plan. Two small test files remain in a separate namespace in the app’s iCloud container. Never reuse a test ID.

## Configure the official build

A plain `bash build.sh` needs none of these secrets. It produces the community app with a separate bundle identifier, preferences and pairing directory. The repository includes the implementation and Firestore rules. The official release adds the Firebase client settings. The optional Analytics SDK is omitted unless explicitly enabled for a release. Anyone can inspect those settings in a downloaded DMG. [Firebase client API keys](https://firebase.google.com/docs/projects/api-keys) identify a project. Never ship a service-account key, OAuth client secret or signing private key.

1. Create a dedicated Firebase project. Use the default Firestore database in Native mode with locked rules. Run `bash tests/firebase/run.sh` from the repository root with Node 22+ and Java 21+. It runs two synthetic users against local emulators. From `firebase/`, deploy with `firebase deploy --only firestore:rules --project YOUR_PROJECT_ID`. Check the active rules and confirm unsigned requests are denied.
2. Enable Google in Firebase Authentication. Register the Apple app for `local.costlens.CodexMeter` and enable a native iOS OAuth client with that bundle ID. Confirm the project's firebaseapp.com domain is authorized. Download the client plist after enabling sign-in. Keep the file outside Git. The build verifies the bundle, OAuth callback, project numbers and allowed fields. For a separate distribution use your own app identity, project and signing setup.
3. **Optional analytics.** Only when approved, link a dedicated Google Analytics property with no ads integrations. Register the event dimensions below. In Apple Developer, use a Developer ID distribution profile with [Keychain Sharing](https://firebase.google.com/docs/ios/troubleshooting-faq#macos-keychain-sharing). The signing script limits the group to the app ID. Store the client settings and profile in the GitHub secrets above. Only after verifying the link and sharing settings, set the repository variable `COST_LENS_ANALYTICS` to `true` for a release with optional analytics. With this variable unset, the official build supports Google sync without including the SDK or analytics controls. New installations use the Mac’s Region setting, which may differ from physical location. Verify that the regional defaults are appropriate for the intended distribution before enabling analytics. Keep SDK collection disabled in Info.plist until the app checks the saved preference.
4. Test a signed candidate with dedicated test accounts before wider distribution. For analytics builds, test fresh installs with European (off), non-European (on) and unknown (on) Mac regions. Verify in DebugView that no events arrive when sharing is off and that a saved choice overrides a region change. Turn it off, relaunch and confirm no new events. Verify that upgrading a configured Mac with no stored analytics choice keeps sharing off. Exercise a failed code, a successful code pair, a cancelled upgrade and a successful upgrade. On two networks, sign into both Macs, change a plan and refresh both. Verify a single shared request counts once. Check pause, sign-out, restart and deletion on synthetic data. Turn sharing off and verify new events stop. Monitor Firestore usage and [quotas](https://firebase.google.com/docs/firestore/quotas) before opening to more users.

## Reading product analytics

Measure **installations with sharing enabled**. A person can use multiple Macs. A Mac that opts in later has no earlier events. Opting out clears local event limits. An opt-in rate cannot be inferred from this sample. Use the built-in approximate region only for large groups.

Register `sync_mode`, `entry_point`, `outcome`, `feature_name` and `reason_group` as [event-scoped dimensions](https://support.google.com/analytics/answer/14239696). Use the same version, region and date range for comparisons.

| Question | Signal |
| --- | --- |
| Which choice do people try? | `cl_mode_selected` by mode and entry point. Separate onboarding from later upgrades. |
| Do they connect? | Compare `cl_connection` started, success, cancelled and failed per mode. Failures have a broad reason. Code pairing counts both ends. Retries can produce multiple attempts. |
| Do they reach another Mac? | In a seven-day funnel, follow an onboarding choice with connection success and then `cl_multi_mac` in the same mode. This last event fires once per sharing installation and mode when multiple devices are observed. Existing groups and older contributions also qualify. Keep late opt-ins separate. |
| Do people launch and return to the app? | `cl_app_started` records a consenting startup or enabling sharing during a session. `cl_engagement` records a menu visit per mode per UTC day. Break down `cl_feature_opened` by feature. `cl_plan_setup` distinguishes saving and skipping. |
| How often does sync struggle? | `cl_sync` records results and Google sync controls. Background results are capped at one per outcome, mode and UTC day. They measure affected installations, not a per-request error rate. |

Never join analytics with Firebase Authentication or Firestore records. Custom events accept only fixed categories. [User disclosure](../docs/coverage.md#optional-analytics).

## Publish

1. Set the version and increment the build number in `Info.plist`. Merge to `main` and check that [Mac build and release](https://github.com/shimoverse/codex-cost-lens/actions/workflows/mac-release.yml) passed for the intended commit.
2. Push a matching tag, for example `git tag v0.9.0 <tested-commit>` and `git push origin v0.9.0`. The tag must point to a commit on the history of `main`.
3. The workflow signs the app and disk image, waits for Apple to accept the submission, attaches the ticket, then checks the mounted app and the disk image with Gatekeeper. It publishes `Cost-Lens.dmg` and its SHA-256 checksum. It compares the tagged download and, when applicable, the latest download with the signed files. For private repositories it uses authenticated downloads. For public repositories it verifies anonymous downloads before enabling the [latest release link](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases) in the main README.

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

For local signing with analytics, set `COST_LENS_ANALYTICS=true` and point `COST_LENS_PROFILE` to the profile. For all signed builds, set `COST_LENS_FIREBASE_PLIST` to a path outside the repository, `SIGN_ID` to the Developer ID Application identity and `NOTARY_PROFILE` to a saved notarytool keychain profile. Run `bash packaging/package.sh release`. This submits the disk image to Apple and writes verified files under `.build/dist` without publishing to GitHub.
