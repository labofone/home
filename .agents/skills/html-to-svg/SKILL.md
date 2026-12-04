---
name: html-to-svg
description: Use when a request asks for an SVG made from HTML or a live web page — exporting a rendered component, capturing a page as vector, producing a static SVG illustration of a UI, or turning a design into a downloadable .svg. Also use for html-to-image, toSvg, foreignObject captures, or embedded-font SVG exports.
---

# HTML to SVG

## Overview

**Default tool: [html-to-image](https://github.com/bubkoo/html-to-image)** (`toSvg`). One call captures a rendered DOM node into a standalone `.svg`, with styles, images, and web fonts embedded. Do not hand-author `<text>`/`<rect>` SVGs or wrap a PNG screenshot when the source is HTML.

Hand-authoring is for when the user explicitly wants editable vector primitives or the consumer cannot render `foreignObject` (Figma, Illustrator, some Inkscape versions).

## Workflow

1. **Render the page** at a fixed viewport (dev server or `file://`). Freeze animations/transitions, dismiss overlays and skeletons, wait for `document.fonts.ready` and all images.
2. **Capture** the target node with `toSvg`. Defaults are usually right; pass options only for a reason.
3. **Save** the returned data URL to disk and decode it with `scripts/extract-svg.py`.
4. **Verify** by rendering the `.svg` headlessly and looking at it; confirm the file contains `foreignObject` and `@font-face`.

### In-page capture

```js
const { toSvg } = await import('https://cdn.jsdelivr.net/npm/html-to-image@1/+esm');
await document.fonts.ready;

const node = document.querySelector('main');          // the element to capture
const dataUrl = await toSvg(node, {
  pixelRatio: 2,                                      // crisp; doubles file size
  backgroundColor: null,                              // keep transparency
  cacheBust: true,                                    // avoid stale images
  preferredFontFormat: 'woff2',                       // don't embed every font format
});
```

The page can also load the UMD build with `<script src="https://cdn.jsdelivr.net/npm/html-to-image@1/dist/html-to-image.js">` (`window.htmlToImage`).

### Drive it with playwright-cli

```bash
playwright-cli open http://localhost:3000/editor
playwright-cli --raw eval "async () => { const { toSvg } = await import('https://cdn.jsdelivr.net/npm/html-to-image@1/+esm'); await document.fonts.ready; return toSvg(document.querySelector('main'), { pixelRatio: 2, cacheBust: true }); }" > /tmp/opencode/capture.txt
python3 ~/.agents/skills/html-to-svg/scripts/extract-svg.py /tmp/opencode/capture.txt /tmp/opencode/page.svg
```

`--raw eval` prints the returned string JSON-quoted; the extractor strips the quotes.

### No node / no playwright-cli

Headless Chromium can do the whole job. Have the page write the data URL into `<pre id="out">`, dump the DOM, then extract:

```bash
CHROME=$(ls ~/.cache/ms-playwright/chromium-*/chrome-linux64/chrome | tail -1)
"$CHROME" --headless=new --no-sandbox --disable-gpu --allow-file-access-from-files \
  --virtual-time-budget=8000 --dump-dom file:///tmp/opencode/page.html > /tmp/opencode/dom.html
python3 ~/.agents/skills/html-to-svg/scripts/extract-svg.py /tmp/opencode/dom.html /tmp/opencode/page.svg
```

Give a font-heavy page 20–30 s of `--virtual-time-budget`. If the dump is small and still contains the original markup, the capture never finished — raise the budget and retry, don't assume a script error.

## Options that matter

| Option | Use |
| --- | --- |
| `pixelRatio` | `2` for crisp output; size and file grow with it |
| `backgroundColor` | `null` keeps transparency; a CSS color paints the capture |
| `filter(node)` | Drop chrome, cursors, dev overlays, hidden UI |
| `fontEmbedCSS` | Fetch once with `getFontEmbedCSS(el)` and reuse across captures |
| `preferredFontFormat` | `'woff2'` embeds one format instead of all |
| `width` / `height` | Force the node size before capture |
| `style` | Overrides applied only during capture (e.g. `{ animation: 'none' }`) |

## Gotchas

- `toSvg` returns a **percent-encoded** `data:image/svg+xml` URL, not base64 (`toPng` is base64). `extract-svg.py` handles both.
- The output is an SVG wrapping `<foreignObject>` with cloned HTML. Browsers render it; Figma/Illustrator/Inkscape may not. If the user needs those, ask before switching approach.
- Fonts loaded through a CSS `@import` are **not** embedded — the library only scans top-level `@font-face` rules. Load the font stylesheet with a `<link>` or inline the `@font-face` block before capture, or the SVG will reference family names it does not carry.
- The clone is laid out again inside `foreignObject`, so line breaks can shift by a word even at the same width. Expect tiny reflow, not pixel-identical wrapping.
- Capture is clipped to the node's box: outer box-shadows, overflowing popovers, and siblings are omitted. Capture a wrapper that contains everything you want.
- Web fonts must be loaded and reachable. Cross-origin stylesheets and `@import` chains can defeat embedding — read the woff2 bytes yourself and inline `@font-face` if needed.
- `<img>` and CSS background images must be same-origin or served with CORS, or they come out blank.
- A tainted `<canvas>` makes the capture fail.
- Very large DOMs can exceed data-URI limits; capture a smaller region or reuse `fontEmbedCSS`.
- Animations, skeletons, and caret blinks land mid-frame. Freeze them first.

## Common mistakes

| Excuse | Reality |
| --- | --- |
| "Hand-built SVG gives cleaner, editable text" | Only build by hand when the user asked for editable primitives. Otherwise the library is the required route. |
| "The output is bloated" | 100–250 KB of embedded fonts is normal. Optimize after; don't switch methods. |
| "`foreignObject` isn't real SVG" | It is a valid SVG file and renders in every browser; only switch if the consumer can't render it. |
| "No node installed, so it's impossible" | Load the ESM/UMD build from a CDN inside the page. |
| "A screenshot is close enough" | A PNG wrapped in `<svg>` is not vector and scales badly. Use `toSvg`. |

Red flags: about to write `<text>` by hand for an HTML page, about to embed a PNG, about to measure font widths manually.

## Verify before delivering

```bash
# look at it
"$CHROME" --headless=new --no-sandbox --hide-scrollbars --window-size=1440,1000 \
  --screenshot=/tmp/opencode/check.png file:///tmp/opencode/page.svg
```

Check the decoder's report: node width/height, `foreignObject`, `@font-face`, byte size. Compare against the live page once; do not iterate on pixel diffs.
