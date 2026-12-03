#!/usr/bin/env python3
"""Runs the real panel page in headless Chromium with a fake `window.sketchup`
that answers like Ruby would. Checks the version handshake, the stale-install
warning and a button round trip; saves a screenshot.

    python3 tests/ui_test.py [screenshot.png]      (pip install playwright; playwright install chromium)
"""
import glob, os, re, sys
from playwright.sync_api import sync_playwright

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
html = glob.glob(os.path.join(ROOT, "src", "*", "ui", "index.html"))[0]
version = re.search(r'const VERSION = "([^"]+)"', open(os.path.join(os.path.dirname(html), "app.js")).read()).group(1)
shot = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "dist", "panel.png")
os.makedirs(os.path.dirname(shot), exist_ok=True)

FAKE = """
window.__calls = [];
window.sketchup = {
  ready() { __calls.push('ready'); setTimeout(() => App.init({ version: window.__rubyVersion, selected: 3 }), 0); },
  number() { __calls.push('number'); setTimeout(() => App.done({ count: 3 }), 0); },
  log(m) { __calls.push('log:' + m); },
};
"""
fails = 0
def check(label, ok, detail=""):
    global fails
    fails += 0 if ok else 1
    print(("ok   " if ok else "FAIL ") + label + ("" if ok or not detail else f"  ({detail})"))

with sync_playwright() as p:
    b = p.chromium.launch()
    for ruby_version, stale in ((version, False), ("0.0.1", True)):
        pg = b.new_page(viewport={"width": 420, "height": 520})
        errs = []
        pg.on("pageerror", lambda e: errs.append(str(e)))
        pg.add_init_script(f"window.__rubyVersion = {ruby_version!r};" + FAKE)
        pg.goto("file://" + html)
        pg.wait_for_timeout(200)
        toast = pg.inner_text("#toast") if pg.is_visible("#toast") else ""
        if stale:
            check("stale install warns to restart SketchUp", "Restart SketchUp" in toast, toast)
        else:
            check("handshake with matching versions is quiet", toast == "", toast)
            check("button enabled with 3 selected", not pg.is_disabled("#bNumber"))
            pg.click("#bNumber")
            pg.wait_for_timeout(100)
            check("button calls Ruby and shows the result", "number" in pg.evaluate("__calls") and "Numbered 3" in pg.inner_text("#toast"))
            pg.screenshot(path=shot)
        check(f"no page errors (Ruby v{ruby_version})", not errs, "; ".join(errs))
        pg.close()
    b.close()
print("screenshot:", shot)
sys.exit(1 if fails else 0)
