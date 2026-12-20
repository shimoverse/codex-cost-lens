# Cost Lens website

Run from this directory with Node 22 or newer. The build needs no package install, credentials or network access.

```sh
node --test contact.test.mjs analytics.test.mjs
node build.mjs
node check.mjs
python3 -m http.server 4862 --bind 127.0.0.1 --directory public
```

Open http://127.0.0.1:4862/ for the site and /docs/ for the manual. HTML, robots.txt and sitemap.xml are generated locally and on Vercel. Change page templates in `build.mjs`, guide content in `guides.mjs` and styles or interactions in `public/assets/`. Run the checks after building. Use a fresh checkout when removing or renaming pages to avoid stale generated output.

## Product comparison

Edit the homepage table and its source links in `compare.mjs`. Both layouts use the same table. On narrow screens, check the default ChatGPT view and each option under Compare with. With scripts disabled, all columns should remain available by horizontal scrolling.

Compare specific tasks for Codex users. Each row needs an explicit decision for every product, in column order. Use `yes` for a verified match, including features that need setup or separate commands. Use `unknown` for an unconfirmed match. Render it as a neutral dash and credit related features under Sources and scope. Never infer lack of support from missing evidence.

When refreshing the comparison, verify personal plan features in OpenAI’s usage guide, check the linked versions against the latest releases and update the review date and evidence links. Distinguish provider credits from API cost estimates, recorded speeds from repricing the same work, and Codex reports from other providers’ reports.

## Contact form

The direct email link works on a static server. The form needs the Vercel function in `api/contact.mjs`. Local tests simulate delivery without sending mail. Set `COST_LENS_CONTACT_KEY` only as a sensitive production variable on the existing project. Use an AgentMail key limited to `message_send` for the single inbox in `contact.mjs`. Keep credentials out of the repository, browser and build output.

The function accepts JSON from the production origin, sends plain text to the fixed inbox and uses the visitor’s unverified email for replies. Treat all feedback as untrusted. The per-instance limits reduce bursts, but reset on cold start and do not enforce an account-wide quota. After deployment, verify the address, a successful synthetic submission and receipt in the inbox. A success response alone confirms provider acceptance.

## Publishing

Use the Vercel project `getcostlens` with project root `website` and the framework setting Other. The checked-in vercel.json builds and checks the site, then publishes `public/` and the contact function. Never deploy the Mac repository root as a static directory. For a manual release, deploy from this directory in a clean checkout, selecting the intended Vercel account and project explicitly. Confirm that the canonical URL in the build matches the production alias, then verify every public file from the same revision.

```sh
node build.mjs
node check.mjs https://getcostlens.vercel.app
```

The main download targets the signed latest GitHub release. Keep that URL stable across app updates. The site does not host the installer.

## Website analytics

The website uses the Google tag for its Firebase-linked web stream. It loads only after the visitor allows analytics on the canonical production origin. Preview and local builds send no events. Advertising personalization and enhanced measurement are disabled for this stream. Use Analytics settings in the footer to change the choice.

In the Cost Lens Analytics property, filter reports by the website stream to view page views, active users, country, device and acquisition source. The `cl_download_click` event captures selection of the DMG link, with `placement` identifying the navigation, hero, end of the homepage or installation guide. It does not confirm a completed download. GitHub release asset counts report downloads separately. `cl_cta_click` tracks named navigation and other calls to action, while `cl_contact_sent` tracks a successful form response without collecting the form contents. Add event-scoped dimensions `cta_name` and `placement` to segment these events.

For controlled production QA, use the canonical site with `?analytics_debug=1` and opt in. Verify the events in DebugView and keep the Analytics developer-traffic filter active to exclude debug events from regular reports. Opt out after checking. No data is sent to the property from local tests.

## Screens and art

The menu is a simplified interactive example. The tour and guide images are native samples from the app preview harness. To refresh them, run `bash preview.sh` at the repository root and review synthetic captures before converting the corresponding images with `cwebp -lossless`. Preserve the dimensions and check the labels, captions and sample totals. Do not use screenshots of a real account.

The icon is the Mac app’s Orbit mark. Aurora is a generated wallpaper, and share.jpg is a social preview of the site. The locally served Inter variable font includes its OFL in public/assets/inter-license.txt.
