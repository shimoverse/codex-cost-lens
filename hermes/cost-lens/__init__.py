"""Optional Hermes observer for ChatGPT Cost Lens. No network access or transcript reads."""

import hashlib
import json
import os
import re
from datetime import datetime, timezone
from pathlib import Path

_ROOT = Path.home() / "Library" / "Application Support" / "Cost Lens" / "Hermes"


def _observe(**event):
    # Only direct subscription requests with Hermes' normalized accounting fields.
    # A Codex app-server run already has a separate local log.
    if (event.get("provider") != "openai-codex"
            or event.get("api_mode") != "codex_responses"
            or event.get("base_url") not in ("https://chatgpt.com/backend-api/codex",
                                             "https://chatgpt.com/backend-api/codex/")
            or event.get("error") is not None or event.get("error_type") is not None
            or event.get("moa_references")):
        return
    request = event.get("api_request_id")
    ended = event.get("ended_at")
    usage = event.get("usage")
    if (not isinstance(request, str) or not request.strip() or len(request) > 512
            or type(ended) not in (float, int) or not isinstance(usage, dict)):
        return
    counts = [usage.get(k) for k in ("prompt_tokens", "input_tokens", "cache_read_tokens",
                                      "cache_write_tokens", "output_tokens")]
    if any(type(n) is not int or not 0 <= n <= 100_000_000 for n in counts):
        return
    prompt, uncached, cached, writes, output = counts
    if not prompt or prompt != uncached + cached + writes:
        return
    model = event.get("response_model") or event.get("model")
    if not isinstance(model, str) or not re.fullmatch(
            r"gpt-[0-9](?:\.[0-9]{1,2})?(?:-(?:luna|terra|sol|astra|codex|mini|nano|pro))?", model):
        model = "unknown"
    try:
        day = datetime.fromtimestamp(ended, timezone.utc).date()
        record = dict(id=hashlib.sha256(request.encode()).hexdigest(), ended=ended,
                      model=model, prompt=prompt, cached=cached, writes=writes, output=output)
        # These fields are optional and vary by Hermes version and route.
        # Never inspect request bodies or infer effort from a token count.
        effort = event.get("reasoning_effort", usage.get("reasoning_effort"))
        if isinstance(effort, str) and effort in ("none", "minimal", "low", "medium", "high", "xhigh", "max"):
            record["effort"] = effort
        reasoning = usage.get("reasoning_tokens")
        if type(reasoning) is int and 0 <= reasoning <= output:
            record["reasoning"] = reasoning
        # A requested tier may have been downgraded. Take only the returned
        # service tier from the sanitized response, never the request or config.
        response = event.get("response")
        tier = response.get("service_tier") if isinstance(response, dict) else None
        if tier in ("fast", "priority"):
            record["served"] = "fast"
        elif tier in ("default", "standard"):
            record["served"] = "standard"
        data = (json.dumps(record, separators=(",", ":"), allow_nan=False) + "\n").encode()
        _ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        if _ROOT.is_symlink() or _ROOT.parent.is_symlink():
            return
        flags = os.O_APPEND | os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK
        fd = os.open(_ROOT / f"usage-{day}.jsonl", flags, 0o600)
        try:
            os.write(fd, data)
        finally:
            os.close(fd)
    except (ValueError, OSError, OverflowError):
        # Observers must never affect the underlying request or log its contents.
        return


def register(ctx):
    ctx.register_hook("post_api_request", _observe)
    ctx.register_hook("post_auxiliary_call", _observe)
