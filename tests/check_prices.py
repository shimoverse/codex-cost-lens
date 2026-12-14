"""Compare Cost Lens's bundled rates with OpenAI's public Standard pricing table.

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
NUMBER = r"[0-9]+(?:\.[0-9]+)?"
TUPLE = re.compile(
    rf'"([a-z0-9.-]+)"\s*:\s*\(\s*({NUMBER})\s*,\s*({NUMBER})\s*,\s*({NUMBER})\s*\)'
)
COLUMNS = [f"{size} context {kind}" for size in ("Short", "Long")
           for kind in ("input", "output", "cached input", "30m write")]


def bundled(source):
    # Reject partial parses. A newly added model must not silently escape review.
    table = re.search(r"\blet prices\b[^=]*=\s*\[([^\]]*)\]", source)
    if not table:
        raise ValueError("Cannot find the prices dictionary in Meter.swift")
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


def compare(rates, markdown):
    headings = re.split(r"(?m)^### Standard pricing data[ \t]*$", markdown)
    if len(headings) != 2:
        raise ValueError("Expected exactly one Standard pricing section")
    # Only read its first table. Fast and Batch can reuse the same model IDs.
    lines = headings[1].strip().splitlines()
    rows = []
    for line in lines:
        if not line.startswith("|") or not line.endswith("|"):
            break
        rows.append([cell.strip() for cell in line[1:-1].split("|")])
    if len(rows) < 3:
        raise ValueError("Missing Standard pricing table")
    header, separator, *data = rows
    if (header[0] != "Model" or len(set(header)) != len(header)
            or not set(COLUMNS).issubset(header) or len(header) != len(separator)
            or not all(re.fullmatch(r":?-{3,}:?", cell) for cell in separator)):
        raise ValueError("Unexpected Standard pricing columns")
    errors = []
    for model, expected in rates.items():
        matches = [row for row in data if row[0] == model]
        if len(matches) != 1 or len(matches[0]) != len(header):
            errors.append(f"{model} has a missing, duplicate or incomplete Standard row")
            continue
        for column, price in zip(COLUMNS, expected):
            value = matches[0][header.index(column)]
            if not re.fullmatch(r"\$" + NUMBER, value):
                errors.append(f"{model} {column} has an unreadable rate")
            elif Decimal(value[1:]) != price:
                errors.append(f"{model} {column} bundled ${price} / OpenAI {value} per million")
    if errors:
        raise ValueError("\n".join(errors))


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
    print("PASS • offline pricing source, model, column and rate checks")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true", help="Run offline checks only")
    if parser.parse_args().self_test:
        self_test()
        return
    print(f"Checking Standard text rates against {SOURCE}", flush=True)
    rates = bundled(METER.read_text(encoding="utf-8"))
    raw = subprocess.check_output([
        "curl", "--disable", "--proto", "=https", "--fail", "--silent", "--show-error",
        "--max-time", "30", "--retry", "2", "--max-filesize", "2000000",
        "--header", "Accept: text/markdown", SOURCE,
    ])
    compare(rates, raw.decode("utf-8"))
    print(f"PASS • {len(rates)} models, {len(COLUMNS) * len(rates)} Standard rates "
          "(short and long input, cached input, 30-minute write and output)")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Pricing review required. Bundled prices are unchanged.\n{error}")
