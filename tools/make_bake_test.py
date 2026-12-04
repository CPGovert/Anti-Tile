#!/usr/bin/env python3
"""Make dist/bake_test.html: tools/bake_test.html with bake.js inlined, so it is
one file Chris can double-click (no other files needed).

    python3 tools/make_bake_test.py
"""
import glob, os
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
page = open(os.path.join(ROOT, "tools", "bake_test.html"), encoding="utf-8").read()
js_path = glob.glob(os.path.join(ROOT, "src", "*", "ui", "bake.js"))[0]
tag = '<script src="../src/%s/ui/bake.js"></script>' % os.path.basename(os.path.dirname(os.path.dirname(js_path)))
assert tag in page, "script tag not found"
page = page.replace(tag, "<script>\n" + open(js_path, encoding="utf-8").read() + "\n</script>")
import re
app = open(os.path.join(os.path.dirname(js_path), "app.js"), encoding="utf-8").read()
page = page.replace("{{VERSION}}", re.search(r'const VERSION = "([^"]+)"', app).group(1))
os.makedirs(os.path.join(ROOT, "dist"), exist_ok=True)
out = os.path.join(ROOT, "dist", "bake_test.html")
open(out, "w", encoding="utf-8").write(page)
print("wrote", os.path.relpath(out, ROOT))
