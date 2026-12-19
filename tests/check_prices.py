"""Compare Cost Lens's bundled rates with OpenAI's public Standard, Fast and tool prices.

Run with --self-test for offline parser checks. This never rewrites the app's rates.
"""

import argparse
from decimal import Decimal
from pathlib import Path
import re
import subprocess
import sys


SOURCE = "https://developers.openai.com/api/docs/pricing.md"
METER = Path(__file__).resolve().parents[1] / "Meter.swift"
COMPARISON = METER.with_name("ComparisonModel.swift")
NUMBER = r"[0-9]+(?:\.[0-9]+)?"
TUPLE = re.compile(
    rf'"([a-z0-9.-]+)"\s*:\s*\(\s*({NUMBER})\s*,\s*({NUMBER})\s*,\s*({NUMBER})\s*\)'
)
COLUMNS = [f"{size} context {kind}" for size in ("Short", "Long")
           for kind in ("input", "output", "cached input", "30m write")]


def bundled(source, name="prices"):
    # Reject partial parses. A newly added model must not silently escape review.
    table = re.search(rf"\blet {re.escape(name)}\b[^=]*=\s*\[([^\]]*)\]", source)
    if not table:
        raise ValueError(f"Cannot find the {name} dictionary in Meter.swift")
    body = re.sub(r"//[^\n]*", "", table[1]).strip()
    result = {}
    while body:
        entry = TUPLE.match(body)
        if not entry or entry[1] in result:
            raise ValueError("Malformed or duplicate model in Meter.swift")
        model, *values = entry.groups()
        i, c, o = map(Decimal, values)
        if min(i, c, o) <= 0:
            raise ValueError(f"{model} has a nonpositive price")
        # Match the app's 30-minute write assumption and full-request long rates.
        write = i * Decimal("1.25")
        result[model] = [i, o, c, write, i * 2, o * Decimal("1.5"), c * 2, write * 2]
        body = body[entry.end():].lstrip()
        if body and not body.startswith(","):
            raise ValueError("Unexpected prices dictionary format")
        body = body[1:].lstrip()
    if not result:
        raise ValueError("Empty prices dictionary")
    return result


def table(text, label):
    # Only the first table belongs to the selected rate section.
    rows = []
    for line in text.strip().splitlines():
        if not line.startswith("|") or not line.endswith("|"):
            break
        rows.append([cell.strip() for cell in line[1:-1].split("|")])
    if len(rows) < 3:
        raise ValueError(f"Missing {label} pricing table")
    header, separator, *data = rows
    if (len(set(header)) != len(header) or any(len(row) != len(header) for row in rows)
            or not all(re.fullmatch(r":?-{3,}:?", cell) for cell in separator)):
        raise ValueError(f"Unexpected {label} pricing columns")
    return header, data


def compare(rates, markdown, tier="Standard"):
    headings = re.split(rf"(?m)^### {re.escape(tier)} pricing data[ \t]*$", markdown)
    if len(headings) != 2:
        raise ValueError(f"Expected exactly one {tier} pricing section")
    header, data = table(headings[1], tier)
    if header[0] != "Model" or not set(COLUMNS).issubset(header):
        raise ValueError(f"Unexpected {tier} pricing columns")
    errors = []
    for model, expected in rates.items():
        matches = [row for row in data if row[0] == model]
        if len(matches) != 1 or len(matches[0]) != len(header):
            errors.append(f"{model} has a missing, duplicate or incomplete {tier} row")
            continue
        for column, price in zip(COLUMNS, expected):
            value = matches[0][header.index(column)]
            if not re.fullmatch(r"\$" + NUMBER, value):
                errors.append(f"{tier} {model} {column} has an unreadable rate")
            elif Decimal(value[1:]) != price:
                errors.append(f"{tier} {model} {column} bundled ${price} / OpenAI {value} per million")
    if errors:
        raise ValueError("\n".join(errors))


def compare_models(source, markdown):
    standard = bundled(source)
    fast = bundled(source, "fastPrices")
    if standard.keys() != fast.keys():
        raise ValueError("Standard and Fast support different model lists")
    compare(standard, markdown)
    compare(fast, markdown, "Fast")
    return len(standard)


def compare_tools(source, markdown):
    body = re.findall(r"\benum ComparisonRates\s*\{([^{}]*)\}", source)
    if len(body) != 1:
        raise ValueError("Expected one ComparisonRates enum")

    def check(name, anchor, heading, header, key, column, unit, scale):
        values = re.findall(rf"(?m)^\s*static let {name}\s*=\s*({NUMBER})\s*$", body[0])
        sections = markdown.split(f'<a id="{anchor}"></a>')
        if len(values) != 1 or len(sections) != 2:
            raise ValueError(f"Missing or ambiguous {name} rate")
        # Require the Standard image label. The Batch table has identical model
        # names, column labels and section heading.
        section = sections[1].split('<a id="', 1)[0]
        title, _, content = section.partition("### ")
        kind, _, rows = content.partition("\n")
        expected = "Pricing Table data" if name == "voiceMinute" else "Grouped Pricing Table data"
        if title.split() != heading.split() or kind != expected:
            raise ValueError(f"Unexpected {name} pricing section")
        columns, data = table(rows, name)
        matches = [row for row in data if row[:len(key)] == key]
        if columns != header or len(matches) != 1:
            raise ValueError(f"Missing or ambiguous {key[0]} rate")
        value = matches[0][columns.index(column)]
        rate = re.fullmatch(rf"\$({NUMBER}){re.escape(unit)}", value)
        if not rate or Decimal(rate[1]) <= 0 or Decimal(rate[1]) != Decimal(values[0]) * scale:
            raise ValueError(f"Review {key[0]} {column}. Bundled {values[0]} USD per unit, OpenAI {value}")

    check("search", "built-in-tools", "Tools", ["Tool", "Details", "Pricing"],
          ["Web search", "Web search (incl. images)"], "Pricing",
          " / 1k calls + Search content tokens billed at model rates.", 1000)
    check("voiceMinute", "live-session-duration", "GPT-Live",
          ["Model", "Active audio", "Active audio and video", "Standby"],
          ["gpt-live-1.1"], "Active audio", " / minute", 1)
    for variant in ("sunburst", "flare"):
        check("imageToken", "image-generation", "Images Speed Standard",
              ["Model", "Modality", "Input", "Output", "Cached input"],
              [f"gpt-image-2.6-{variant}", "Image"], "Output", "", 1_000_000)


def self_test():
    local = 'let prices: [String: (Double, Double, Double)] = ["example": (8,0.40,40)]'
    header = "| Model | " + " | ".join(COLUMNS) + " |"
    row = "| example | $8 | $40 | $0.40 | $10 | $16 | $60 | $0.80 | $20 |"
    table = "### Standard pricing data\n" + header + "\n" + "| --- " * 9 + "|\n" + row
    fast = "\n\n### Fast pricing data\n" + header + "\n" + row
    compare(bundled(local), table + fast)
    for source, document in [
        (local.replace("8,", "bad,"), table),
        (local.replace("]", ", \"extra\": invalid]"), table),
        (local, table.replace("$10", "$9")),
        (local, table.replace("$60", "$61")),
        (local, table.replace("$0.40", "-")),
        (local, table.replace("30m write", "12h write")),
        (local, table + "\n" + row),
        (local, table.replace("example", "missing") + fast),
        (local, fast),
    ]:
        try:
            compare(bundled(source), document)
        except ValueError:
            continue
        raise AssertionError("Pricing checker accepted an invalid fixture")
    pair = local + "\n" + local.replace("let prices", "let fastPrices").replace("(8,0.40,40)", "(12,0.60,60)")
    # A deliberately non-2x rate must pass if it matches the published table.
    fast = table.replace("Standard", "Fast").replace(
        row, "| example | $12 | $60 | $0.60 | $15 | $24 | $90 | $1.20 | $30 |")
    both = table + "\n" + fast
    compare_models(pair, both)
    for source, document in [
        (local, both), (pair, table), (pair, both + "\n" + fast),
        (pair.replace("12,0.60", "11,0.60"), both),
        (pair, both.replace("$90", "$91")),
        (pair, both.replace("Fast", "Batch")),
        (pair, both.replace("$12", "-")),
        (pair, both.replace("$1.20", "$1.21")),
        (pair.replace("example", "other", 1), both),
    ]:
        try:
            compare_models(source, document)
        except ValueError:
            continue
        raise AssertionError("Pricing checker accepted an invalid speed fixture")

    extras = """enum ComparisonRates {
        static let search = 0.01
        static let voiceMinute = 0.05
        static let imageToken = 0.00003
    }"""
    tools = """<a id="built-in-tools"></a>
Tools
### Grouped Pricing Table data
| Tool | Details | Pricing |
| --- | --- | --- |
| Web search | Web search (incl. images) | $10.00 / 1k calls + Search content tokens billed at model rates. |
| Web search | Web search preview (reasoning models) | $11.00 / 1k calls + Search content tokens billed at model rates. |
<a id="live-session-duration"></a>
GPT-Live
### Pricing Table data
| Model | Active audio | Active audio and video | Standby |
| --- | --- | --- | --- |
| gpt-live-1.2 | $0.05 / minute | $0.07 / minute | $0.02 / minute |
| gpt-live-1.1 | $0.05 / minute | - | $0.02 / minute |
<a id="image-generation"></a>
Images
Speed
Standard
### Grouped Pricing Table data
| Model | Modality | Input | Output | Cached input |
| --- | --- | --- | --- | --- |
| gpt-image-2.6-sunburst | Image | $8.00 | $30.00 | $2.00 |
| gpt-image-2.6-flare | Image | $8.00 | $30.00 | $2.00 |
"""
    batch = tools[tools.index("### Grouped Pricing Table data", tools.index("Standard")):]
    tools += "Batch\n" + batch.replace("$30", "$15")
    compare_tools(extras, tools)
    for doc in [tools.replace("$10.00", "$11"), tools.replace("1k calls", "10k calls"),
                tools.replace("gpt-live-1.1 | $0.05", "gpt-live-1.1 | $0.02"),
                tools.replace("Active audio |", "Standby |"), tools.replace("gpt-live-1.2", "gpt-live-1.1"),
                tools.replace("Standard", "Batch"), tools.replace("sunburst", "other", 1),
                tools.replace("$30.00", "$15", 1), tools.replace("flare", "sunburst", 1)]:
        try:
            compare_tools(extras, doc)
        except ValueError:
            continue
        raise AssertionError("Pricing checker accepted an invalid tool fixture")
    print("PASS • offline Standard, Fast, search, voice and image rate checks")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true", help="Run offline checks only")
    if parser.parse_args().self_test:
        self_test()
        return
    print(f"Checking Standard, Fast and tool rates against {SOURCE}", flush=True)
    raw = subprocess.check_output([
        "curl", "--disable", "--proto", "=https", "--fail", "--silent", "--show-error",
        "--max-time", "30", "--retry", "2", "--max-filesize", "2000000",
        "--header", "Accept: text/markdown", SOURCE,
    ])
    markdown = raw.decode("utf-8")
    count = compare_models(METER.read_text(encoding="utf-8"), markdown)
    compare_tools(COMPARISON.read_text(encoding="utf-8"), markdown)
    print(f"PASS • {count} models, {len(COLUMNS) * count} rates each for Standard and Fast, "
          "web search, GPT-Live-1.1 active time and GPT-Image-2.6 output")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Pricing review required. Bundled prices are unchanged.\n{error}")
