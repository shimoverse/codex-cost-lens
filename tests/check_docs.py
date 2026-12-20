"""Offline checks for the public installation guides. Run with python3 tests/check_docs.py."""

import re
import sys
import zlib
from html import unescape
from pathlib import Path
from urllib.parse import unquote, urlsplit


ROOT = Path(__file__).resolve().parents[1]
REPO = "https://github.com/shimoverse/codex-cost-lens"
DOWNLOAD = REPO + "/releases/latest/download/Cost-Lens.dmg"
AGENT_GUIDE = "docs/agent-install.md"
PRIVATE = re.compile(r"/Users/[^/\s]+/|-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:sk-|ghp_|github_pat_)[\w-]{24,}")
PNG_CHUNKS = set(b"IHDR PLTE tRNS sRGB gAMA cHRM pHYs IDAT IEND".split())


def links(text):
    # Match each destination separately so a linked image checks both the art and the button.
    text = re.sub(r"`[^`\n]*`", "", text)
    inline = r"""(!\[[^\]\n]*)?\]\(\s*<?([^<>\s)]*)>?(?:\s+["'][^\n]*?["'])?\s*\)"""
    for image, url in re.findall(inline, text):
        yield bool(image), unescape(url)
    for tag, url in re.findall(r"""<(a|img)\s+[^>]*?\b(?:href|src)\s*=\s*["']([^"']*)["']""", text, re.I):
        yield tag.lower() == "img", unescape(url)
    # Dark-mode screenshots in <picture> use srcset instead of the fallback img's src.
    for sources in re.findall(r"""<source\s+[^>]*?\bsrcset\s*=\s*["']([^"']+)["']""", text, re.I):
        for candidate in sources.split(","):
            if candidate.strip():
                yield True, unescape(candidate.split()[0])


def anchors(text):
    names = set(re.findall(r"""<(?:a|h[1-6])\s+(?:name|id)=["']([^"']+)["']""", text))
    for title in re.findall(r"^#{1,6}\s+(.+)$", text, re.M):
        base = re.sub(r"[^\w -]", "", title.lower().strip()).replace(" ", "-")
        name = base
        index = 0
        while name in names:
            index += 1
            name = f"{base}-{index}"
        names.add(name)
    return names


def local_file(root, target):
    # A case mismatch may work locally on macOS but breaks on GitHub.
    if not target.is_relative_to(root) or not target.is_file():
        return False
    while target != root:
        if target not in target.parent.iterdir():
            return False
        target = target.parent
    return True


def check_png(path):
    # Permit only structural, color and display chunks. Reject text, EXIF and trailing data.
    data = path.read_bytes()
    if not data.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"):
        return "invalid PNG header"
    pos = 8
    seen_pixels = False
    while pos + 12 <= len(data):
        end = pos + 8 + int.from_bytes(data[pos:pos + 4], "big")
        kind = data[pos + 4:pos + 8]
        if kind not in PNG_CHUNKS:
            return f"unexpected PNG metadata {kind!r}, export a clean screenshot"
        if end + 4 > len(data) or zlib.crc32(data[pos + 4:end]) != int.from_bytes(data[end:end + 4], "big"):
            return "damaged PNG chunk"
        seen_pixels |= kind == b"IDAT" and end > pos + 8
        if kind == b"IEND":
            if seen_pixels and end == pos + 8 and end + 4 == len(data):
                return None
            break
        pos = end + 4
    return "incomplete PNG or trailing data"


def check(root):
    files = [*root.glob("*.md"), *root.glob("*/README.md"), *root.glob("docs/**/*.md")]
    pages = {}
    for path in sorted(set(files)):
        text = path.read_text(encoding="utf-8")
        if path in (root / "README.md", root / "docs/setup.md", root / AGENT_GUIDE):
            if re.search(r"sign in to GitHub|chat bubble|bubble with a", text, re.I):
                yield f"{path.relative_to(root)} has outdated public installation or menu guidance"
        if PRIVATE.search(text):
            yield f"{path.relative_to(root)} contains a possible secret or private home path"
        pages[path] = re.sub(r"<!--.*?-->|^```.*?^```", "", text, flags=re.S | re.M)

    readme_links = list(links(pages.get(root / "README.md", "")))
    readme = {url for image, url in readme_links if not image}
    if DOWNLOAD not in readme:
        yield f"README.md needs a link to {DOWNLOAD}"
    if not any(url.split("#")[0] in (AGENT_GUIDE, "./" + AGENT_GUIDE) for url in readme):
        yield f"README.md needs a link to {AGENT_GUIDE}"
    if not any(image and url.lower().endswith(".png") for image, url in readme_links):
        yield "README.md needs a screenshot"
    for name in ("app-icon", "menu-bar", "menu", "menu-dark", "community"):
        if (True, f"docs/{name}.png") not in readme_links:
            yield f"README.md needs the {name} preview"

    formats = {".png", ".svg", ".jpg", ".jpeg", ".gif", ".webp", ".heic"}
    images = {path for path in root.glob("docs/**/*") if path.suffix.lower() in formats}
    for page, text in pages.items():
        for image, url in links(text):
            parsed = urlsplit(url)
            if parsed.scheme in ("https", "http", "mailto"):
                if parsed.path.endswith(".dmg") and url != DOWNLOAD:
                    yield f"{page.relative_to(root)} has a noncanonical installer link"
                continue
            target = (page.parent / unquote(parsed.path)).resolve() if parsed.path else page
            fragment = unquote(parsed.fragment)
            if PRIVATE.search(unquote(url)):
                yield f"{page.relative_to(root)} contains a possible private link"
            elif not url or parsed.scheme or parsed.netloc or not local_file(root, target):
                yield f"{page.relative_to(root)} has an invalid local target {url!r}"
            elif image:
                images.add(target)
            elif fragment and target.suffix == ".md" and fragment not in anchors(pages.get(target, "")):
                yield f"{page.relative_to(root)} links to a missing section {url!r}"

    for path in sorted(images):
        if not local_file(root, path.resolve()):
            yield f"{path.relative_to(root)} is not a local image"
        elif path.suffix.lower() == ".png":
            issue = check_png(path)
            if issue:
                yield f"{path.relative_to(root)} has {issue}"
        elif path.suffix.lower() == ".svg":
            text = path.read_text(encoding="utf-8")
            if PRIVATE.search(text) or re.search(r"<metadata\b", text, re.I):
                yield f"{path.relative_to(root)} contains possible private SVG metadata"
        else:
            yield f"{path.relative_to(root)} needs a sanitized PNG or SVG"


if __name__ == "__main__":
    errors = list(check(ROOT))
    if errors:
        sys.exit("\n".join(errors))
    print("Public documentation links, installer, agent guide and image checks passed.")
