"""Synthetic integration fixture, called from HermesTests.swift."""

import hashlib
import json
from pathlib import Path
import runpy
import sys
import time
from types import SimpleNamespace

folder = Path(sys.argv[1])
plugin = runpy.run_path(str(Path(__file__).parent / "cost-lens" / "__init__.py"))
hooks = {}
plugin["register"](SimpleNamespace(register_hook=hooks.__setitem__))
main, aux = hooks["post_api_request"], hooks["post_auxiliary_call"]
main.__globals__["_ROOT"] = folder
stamp = time.time() - 2
event = dict(provider="openai-codex", base_url="https://chatgpt.com/backend-api/codex",
             api_mode="codex_responses", model="gpt-6.3-astra", ended_at=stamp,
             assistant_message="excluded", request_messages=["excluded"], session_id="excluded",
             api_request_id="request-one", reasoning_effort="high",
             usage=dict(prompt_tokens=1000, input_tokens=600, cache_read_tokens=300,
                        cache_write_tokens=100, output_tokens=100, reasoning_tokens=10))
for change in [
    dict(provider="openai"), dict(api_mode="codex_app_server"), dict(error="failed"),
    dict(base_url="https://example.org"), dict(moa_references=["aggregate"]),
    dict(usage=None), dict(api_request_id=""), dict(usage=dict(event["usage"], input_tokens=1000)),
    dict(usage=dict(event["usage"], output_tokens=-1)), dict(ended_at=float("nan")),
]:
    main(**dict(event, **change))
assert not folder.exists()

main(**event)
main(**event)  # A replay must not count twice.
aux(**dict(event, api_request_id="request-two", aux_task="compression", error=None,
           reasoning_effort="excluded", usage=dict(event["usage"], reasoning_tokens=101)))
main(**dict(event, api_request_id="request-three", model="excluded"))
paths = list(folder.glob("*.jsonl"))
assert len(paths) == 1
records = [json.loads(line) for line in paths[0].read_text().splitlines()]
assert len(records) == 4
assert records[0] == dict(id=hashlib.sha256(b"request-one").hexdigest(), ended=stamp,
                          prompt=1000, cached=300, writes=100, output=100, model="gpt-6.3-astra",
                          effort="high", reasoning=10)
assert "reasoning" not in records[2] and "effort" not in records[2]
assert records[-1]["model"] == "unknown"
assert "excluded" not in paths[0].read_text()
assert paths[0].stat().st_mode & 0o077 == 0
