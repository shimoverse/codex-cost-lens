# Contributing to ChatGPT Cost Lens

Use the [community build](README.md#build-from-source) on an Apple silicon Mac running macOS 26 or newer. It has separate app preferences and pairing storage. Building and testing a change requires no access to the maintainers’ services.

## Check a change

1. Start with a branch from the latest `main`. Describe the problem and how someone else can reproduce it using sample data.
2. Run `bash test.sh` for the offline checks, then `bash build.sh`. Launch `.build/Cost Lens.app` to try the result. Quit any other copy first. On first launch choose **Use this Mac only** and **Use last 30 days**. An empty account can have no priced requests.
3. For interface changes, run `bash preview.sh` to inspect the sample screens in `.build/`. Use `bash preview.sh --update-docs` to refresh the public screenshots and icon. Check the diff, including light and dark menus, and keep only relevant changes. The preview uses synthetic records.
4. For sync changes, run `bash tests/firebase/run.sh` with Node 22+ and Java 21+. These checks use local emulators with synthetic accounts. First use downloads the tooling.
5. For a reset companion change, run `bash reset-history/build.sh`. The separate install command schedules local collection and is unnecessary for a build check.

Open a pull request against `main` with what changed, the checks you ran and any limits on testing. [Release packaging](packaging/README.md) is separate.

## Keep reports private where needed

For a [bug report](https://github.com/shimoverse/codex-cost-lens/issues), include macOS and app versions, whether you installed the DMG or built from source, and what you expected to see. Describe whether you used one Mac, code pairing or Google sync.

Use made-up names, paths and counts in examples. Keep personal screenshots, session logs, chat exports, invoices, pairing codes, account IDs, client configuration and credentials out of issues and commits. For a suspected security issue, request a private contact from the maintainers before sharing sensitive details.
