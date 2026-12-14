# Optional Hermes usage

Use this on the Mac running Hermes, under the same macOS login as Cost Lens. Enable it only in a Hermes profile dedicated to your own ChatGPT subscription. Hermes observer events identify the provider but do not prove which ChatGPT account paid for each request.

## Set up once

For a default Hermes profile, run these commands from the Cost Lens source directory. If the destination already exists, review it before replacing any files.

```sh
mkdir -p ~/.hermes/plugins
test ! -e ~/.hermes/plugins/cost-lens && cp -R hermes/cost-lens ~/.hermes/plugins/
hermes plugins enable cost-lens
```

Restart Hermes, including any running gateway. For another profile, use that profile's plugins directory and enable the plugin within the same profile. All enabled profiles under one macOS login contribute to one local set of records. Avoid mixing accounts.

## Coverage

- New, successful direct requests through the `openai-codex` provider using `codex_responses` and the ChatGPT Codex endpoint. Both regular and auxiliary calls can contribute when Hermes reports a request ID, timestamp and normalized token breakdown. Confirm your installed Hermes version supports [observer hooks](https://hermesagent.com/docs/developer-guide/observer-hooks) and [auxiliary events](https://hermesagent.com/docs/user-guide/features/hooks).
- API-key providers, proxies, missing counts, failed requests, aggregate reports and older history are excluded. Codex app-server work is left to Cost Lens's existing Codex reader. Unknown model names are counted as unpriced.
- [Hermes reports cached and uncached input separately](https://github.com/NousResearch/hermes-agent). The plugin checks that these add up to the reported prompt size. The app uses its own standard rates to estimate API cost, even if the subscription route shows no charge in Hermes.

## Privacy and removal

[Hermes plugins](https://hermesagent.com/docs/user-guide/features/plugins) run inside the agent. This plugin has no network calls. It saves the request time, model category, token counts and a hash of the request ID under `~/Library/Application Support/Cost Lens/Hermes/`. It never saves the prompt, response text, account, credentials or original ID. Cost Lens reads the last 135 days. Files remain locally until removed.

Run `hermes plugins disable cost-lens` and restart Hermes to stop new records. To clear local history, remove the files in the folder above. Previously synchronized copies may remain on other Macs.
