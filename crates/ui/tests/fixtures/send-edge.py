#!/usr/bin/env python3
"""Renders the reference frames of tst_SendEdge: the design's CSS for a message's edge light (the
ring, the band, the seal) on cards and a pill, with the app's colors from Theme.qml, by headless
Chrome at a device pixel ratio of 1.

    python3 crates/ui/tests/fixtures/send-edge.py <chrome or chrome-headless-shell>

It writes send-edge-<theme>.png next to itself. The frames are stills: the band at the place the
design's stills show it (background-position 34 % on a card, 30 % on the pill), the seal at its
peak and part way out. tst_SendEdge draws the same grid with SendEdge and compares.
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
THEME = (HERE / "../../qml/foundation/Theme.qml").read_text()
# Cell size, gap and margin of the grid, in px; tst_SendEdge uses the same.
CARD = (300, 100)
PILL = (300, 40)
GAP, MARGIN = 40, 24
# (class, seal or None, pill)
FRAMES = [("is-flying", None, False), ("is-queued", None, False), ("is-still", None, False), ("is-failed", None, False),
          ("", 1.0, False), ("", 1.4, False), ("is-flying", None, True), ("is-failed", None, True)]


def palette(name):
    body = re.search(r'"%s": \{(.*?)\n        \}' % re.escape(name), THEME, re.S).group(1)
    return dict(re.findall(r'(\w+): ("#[0-9a-f]+"|\[.*?\])\s*,?\n', body))


def css(qt):
    h = qt.strip('"#')
    return "#" + (h[2:] + h[:2] if len(h) == 8 else h)  # #AARRGGBB to #RRGGBBAA


def shadow(p):
    layers = re.findall(r'\{ x: (-?\d+), y: (-?\d+), blur: (\d+), spread: (\d+), color: "(#[0-9a-f]+)" \}', p["shadowCardLayers"])
    rings = re.findall(r'\{ width: (\d+), color: "(#[0-9a-f]+)" \}', p["shadowCardRings"])
    parts = ["0 0 0 %spx %s" % (w, css(c)) for w, c in rings] + ["inset 0 1px 0 %s" % css(p["shadowCardHighlight"])]
    return ", ".join(parts + ["%spx %spx %spx %spx %s" % (x, y, b, s, css(c)) for x, y, b, s, c in layers])


def cell(i):
    return MARGIN + (i % 2) * (CARD[0] + GAP), MARGIN + (i // 2) * (CARD[1] + GAP)


def page(name):
    p = palette(name)
    cards = []
    for i, (cls, seal, pill) in enumerate(FRAMES):
        x, y = cell(i)
        w, h = PILL if pill else CARD
        style = ""
        if seal is not None:
            # The seal's two parts: blur 0 to 8 and opacity 0 to 1, then spread 0 to 4, the halo
            # to transparent and opacity 1 to 0 (`seal` past 1 is that part's eased progress).
            o, blur, spread, halo = (seal, 8 * seal, 0, 1) if seal <= 1 else (2 - seal, 8, 4 * (seal - 1), 2 - seal)
            style = "opacity:%s;box-shadow:0 0 0 1px var(--send-seal),0 0 %spx %spx color-mix(in srgb,var(--send-halo) %s%%,transparent)" % (o, blur, spread, halo * 100)
        cards.append('<div class="sx-wrap %s%s" style="left:%dpx;top:%dpx;width:%dpx;height:%dpx"><div class="sx-bg"></div>'
                     '<svg class="sx-line"><rect class="sx-base"/></svg><span class="sx-sheen"></span>'
                     '<span class="sx-sheen sx-sheen--fill"></span><span class="sx-seal" style="%s"></span></div>'
                     % (cls, " sx-pill" if pill else "", x, y, w, h, style))
    return """<!doctype html><meta charset="utf-8"><style>
:root { --canvas: %s; --surface-card: %s; --accent: %s; --send-edge-base: %s; --send-edge-still: %s;
  --send-edge-failed: %s; --send-seal: %s; --send-halo: %s; --shadow-card: %s; }
html, body { margin: 0; background: var(--canvas); }
.sx-wrap { position: absolute; border-radius: 12px; --sx-r: 12px; }
.sx-wrap.sx-pill { border-radius: 16px; --sx-r: 16px; }
.sx-bg { position: absolute; inset: 0; border-radius: inherit; background: var(--surface-card); box-shadow: var(--shadow-card); }
.sx-line, .sx-seal { position: absolute; inset: 0; pointer-events: none; border-radius: inherit; }
.sx-line { width: 100%%; height: 100%%; overflow: visible; }
.sx-line rect { x: 0.5px; y: 0.5px; width: calc(100%% - 1px); height: calc(100%% - 1px); rx: calc(var(--sx-r) - 0.5px); fill: none; stroke-width: 1px; opacity: 0; }
.sx-line .sx-base { stroke: var(--send-edge-base); }
.sx-sheen { position: absolute; inset: 0; border-radius: inherit; padding: 1px; opacity: 0;
  background: linear-gradient(105deg, transparent 0 40%%, var(--accent) 50%%, transparent 60%%) 34%% 0 / 280%% 100%% no-repeat;
  -webkit-mask: linear-gradient(#000 0 0) content-box, linear-gradient(#000 0 0); -webkit-mask-composite: xor; mask-composite: exclude; }
.sx-pill .sx-sheen { background-position: 30%% 0; }
.sx-sheen--fill { padding: 0; -webkit-mask: none; mask: none;
  background-image: linear-gradient(105deg, transparent 0 42%%, color-mix(in oklch, var(--accent) 7%%, transparent) 50%%, transparent 58%%); }
.is-flying .sx-sheen { opacity: 1; }
.is-queued .sx-sheen { opacity: 0.5; }
.is-flying .sx-base, .is-queued .sx-base { opacity: 1; }
.is-still .sx-base { opacity: 1; stroke: var(--send-edge-still); }
.is-failed .sx-base { opacity: 1; stroke: var(--send-edge-failed); }
.sx-seal { opacity: 0; }
</style>%s""" % (css(p["canvas"]), css(p["surfaceCard"]), css(p["accent"]), css(p["sendEdgeBase"]), css(p["sendEdgeStill"]),
                 css(p["sendEdgeFailed"]), css(p["sendSeal"]), css(p["sendHalo"]), shadow(p), "".join(cards))


def main():
    chrome = sys.argv[1]
    width = 2 * MARGIN + 2 * CARD[0] + GAP
    height = 2 * MARGIN + 4 * CARD[1] + 3 * GAP
    for name in ("dark", "light"):
        with tempfile.TemporaryDirectory() as scratch:
            html = Path(scratch) / "edge.html"
            html.write_text(page(name))
            out = HERE / ("send-edge-%s.png" % name)
            subprocess.run([chrome, "--headless", "--no-sandbox", "--hide-scrollbars", "--force-device-scale-factor=1",
                            "--window-size=%d,%d" % (width, height), "--screenshot=%s" % out, html.as_uri()],
                           check=True, capture_output=True)
            print(out)


if __name__ == "__main__":
    main()
