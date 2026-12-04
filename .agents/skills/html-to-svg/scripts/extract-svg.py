#!/usr/bin/env python3
"""Extract an SVG file from an html-to-image data URL.

Usage:
    python3 extract-svg.py INPUT OUTPUT.svg

INPUT may be:
  - a raw data URL already on disk
  - a DOM dump containing <pre id="out">DATA_URL</pre>
  - a plain .svg / XML document

Handles both percent-encoded (toSvg) and base64 (toPng-style) payloads.
"""
import base64
import html
import json
import os
import re
import sys
import urllib.parse

SIZE_LIMIT = 50 * 1024 * 1024


def read_input(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    m = re.search(r'<pre[^>]*id=["\']out["\'][^>]*>(.*?)</pre>', text, re.S)
    if m:
        text = html.unescape(m.group(1))
    return text.strip()


def decode(text):
    text = html.unescape(text.strip())
    # playwright-cli --raw prints the JS string with surrounding JSON quotes
    if len(text) > 1 and text[0] == '"' and text[-1] == '"':
        try:
            text = json.loads(text)
        except ValueError:
            text = text[1:-1]
    if text.startswith("data:"):
        header, _, payload = text.partition(",")
        if ";base64" in header:
            raw = base64.b64decode(payload)
        else:
            raw = urllib.parse.unquote_to_bytes(payload)
    elif text.startswith("<svg") or text.startswith("<?xml"):
        raw = text.encode("utf-8")
    else:
        raise SystemExit("input is neither a data URL nor an SVG document")
    if not raw.lstrip().startswith((b"<svg", b"<?xml")):
        raise SystemExit("decoded payload does not look like SVG")
    return raw


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    src, dst = sys.argv[1], sys.argv[2]
    raw = decode(read_input(src))
    if len(raw) > SIZE_LIMIT:
        raise SystemExit(f"refusing to write {len(raw)} bytes (over {SIZE_LIMIT})")
    os.makedirs(os.path.dirname(os.path.abspath(dst)), exist_ok=True)
    with open(dst, "wb") as fh:
        fh.write(raw)

    head = raw[:4000].decode("utf-8", "replace")
    dims = re.search(r'<svg[^>]*?\bwidth="([^"]+)"[^>]*?\bheight="([^"]+)"', head)
    print(f"wrote {dst} ({len(raw)} bytes)")
    print("dimensions:", f"{dims.group(1)} x {dims.group(2)}" if dims else "unknown")
    print("foreignObject:", b"foreignObject" in raw)
    print("@font-face:", b"@font-face" in raw)


if __name__ == "__main__":
    main()
