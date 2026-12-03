#!/usr/bin/env python3
"""Opens the standalone bake test page (dist/bake_test.html, made by
tools/make_bake_test.py) in headless Chromium: no errors, previews draw, a
full-size bake finishes and produces a JPG.   python3 tests/bake_page_test.py"""
import os, subprocess, sys
from playwright.sync_api import sync_playwright
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
subprocess.run([sys.executable, os.path.join(ROOT, "tools", "make_bake_test.py")], check=True, capture_output=True)
fails = 0
def check(label, ok, detail=""):
    global fails
    fails += 0 if ok else 1
    print(("ok   " if ok else "FAIL ") + label + ("" if ok or not detail else f"  ({detail})"))
VARIETY = """id => { const c = document.getElementById(id), d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data, s = new Set();
  for (let i = 0; i < d.length; i += 4 * 61) s.add(d[i] >> 3 << 10 | d[i + 1] >> 3 << 5 | d[i + 2] >> 3); return s.size; }"""
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1320, "height": 1000})
    errs = []; pg.on("pageerror", lambda e: errs.append(str(e)))
    pg.goto("file://" + os.path.join(ROOT, "dist", "bake_test.html")); pg.wait_for_timeout(3000)
    for cv in ("cvPlain", "cvBake", "cvClose", "cvSeam"):
        check(f"{cv} draws", pg.evaluate(VARIETY, cv) > (4 if cv == "cvPlain" else 30))  # a plain repeat from far away is very even
    check("sharpness / size info", "px/ft" in pg.inner_text("#sizeInfo") and "MB" in pg.inner_text("#sizeInfo"), pg.inner_text("#sizeInfo"))
    pg.fill("#varSize", "100"); pg.dispatch_event("#varSize", "input"); pg.select_option("#tiles", "4"); pg.wait_for_timeout(800)
    check("variation bigger than the bake is capped with a note", "smaller than the bake" in pg.inner_text("#varNote"), pg.inner_text("#varNote"))
    pg.select_option("#outSize", "1024"); pg.wait_for_timeout(500)
    pg.click("#bBake"); pg.wait_for_function("!document.getElementById('bSave').disabled", timeout=60000)
    check("full bake finishes with a JPG", "MB" in pg.inner_text("#bakeInfo"), pg.inner_text("#bakeInfo"))
    check("no page errors", not errs, "; ".join(errs))
    b.close()
sys.exit(1 if fails else 0)
