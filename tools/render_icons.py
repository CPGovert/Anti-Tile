#!/usr/bin/env python3
"""Render every icon SVG in src/<plugin>/icons/ to a 24px PNG next to it
(SketchUp on Mac wants PNG/PDF; Windows uses the SVG) plus a preview sheet.

    python3 tools/render_icons.py      (needs: pip install playwright; playwright install chromium)

Icon style used across CG Tools: 24x24 viewBox, dark grey #3a3f47 outlines at
1.5px, white fills, one accent (blue #1a73c9 arrows, orange #f5a524 highlight),
no text - Trimble-like.
"""
import glob, os, sys
from playwright.sync_api import sync_playwright

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
svgs = sorted(glob.glob(os.path.join(ROOT, "src", "*", "icons", "*.svg")))
if not svgs:
    sys.exit("no icons found in src/<plugin>/icons/")
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page()
    for f in svgs:
        pg.set_viewport_size({"width": 24, "height": 24})
        pg.set_content(f"<html><body style='margin:0;background:transparent'>{open(f).read()}</body></html>")
        pg.screenshot(path=f[:-4] + ".png", omit_background=True, clip={"x": 0, "y": 0, "width": 24, "height": 24})
        print("rendered", os.path.relpath(f[:-4] + ".png", ROOT))
    cells = "".join(f"<div style='display:inline-block;margin:8px;text-align:center;font:11px sans-serif'>"
                    f"<div style='width:72px;height:72px'>{open(f).read().replace('width=\"24\" height=\"24\"', 'width=\"72\" height=\"72\"')}</div>"
                    f"{os.path.basename(f)[:-4]}</div>" for f in svgs)
    pg.set_viewport_size({"width": 600, "height": 140})
    pg.set_content(f"<html><body style='margin:8px;background:#fff'>{cells}</body></html>")
    out = os.path.join(ROOT, "docs", "icons.png")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    pg.screenshot(path=out, full_page=True)
    print("preview", os.path.relpath(out, ROOT))
    b.close()
