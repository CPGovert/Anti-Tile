#!/usr/bin/env python3
"""Turn this template into a new extension (run once, right after creating a
repo from the template).

    python3 tools/new_extension.py "Fence Builder"
    python3 tools/new_extension.py "Fence Builder" --id cg_fence --module Fence

Renames cg_my_tool -> cg_<name>, module MyTool -> <Name>, "My Tool" -> your
name, everywhere in src/, tests/, README.md and CLAUDE.md, and renames the
files. Then: edit the description in the loader, run tests/run_all.sh.
"""
import argparse, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OLD_ID, OLD_MOD, OLD_NAME, OLD_DICT = "cg_my_tool", "MyTool", "My Tool", "CGMyTool"

ap = argparse.ArgumentParser()
ap.add_argument("name", help='display name, e.g. "Fence Builder"')
ap.add_argument("--id", help="plugin id / folder name (default cg_<name_in_snake_case>)")
ap.add_argument("--module", help="Ruby module name (default NameInCamelCase)")
a = ap.parse_args()

words = re.findall(r"[A-Za-z0-9]+", a.name)
if not words:
    sys.exit("Name needs letters or digits")
new_id = a.id or "cg_" + "_".join(w.lower() for w in words)
new_mod = a.module or "".join(w[:1].upper() + w[1:] for w in words)
if not re.fullmatch(r"[a-z][a-z0-9_]*", new_id):
    sys.exit(f"--id must be lower_snake_case: {new_id}")
if not re.fullmatch(r"[A-Z][A-Za-z0-9]*", new_mod):
    sys.exit(f"--module must be CamelCase: {new_mod}")
if not os.path.exists(os.path.join(ROOT, "src", OLD_ID + ".rb")):
    sys.exit("This repo has already been renamed (src/cg_my_tool.rb not found).")

subs = [(OLD_DICT, "CG" + new_mod), (OLD_ID, new_id), (OLD_MOD, new_mod), (OLD_NAME, a.name)]
TEXT = (".rb", ".js", ".html", ".css", ".md", ".py", ".sh", ".json", ".svg")
changed = 0
for base in ("src", "tests", "README.md", "CLAUDE.md"):
    p0 = os.path.join(ROOT, base)
    paths = [p0] if os.path.isfile(p0) else [os.path.join(r, f) for r, _, fs in os.walk(p0) for f in fs]
    for p in paths:
        if not p.endswith(TEXT):
            continue
        s = open(p, encoding="utf-8").read()
        t = s
        for old, new in subs:
            t = t.replace(old, new)
        if t != s:
            open(p, "w", encoding="utf-8").write(t)
            changed += 1
os.rename(os.path.join(ROOT, "src", OLD_ID), os.path.join(ROOT, "src", new_id))
os.rename(os.path.join(ROOT, "src", OLD_ID + ".rb"), os.path.join(ROOT, "src", new_id + ".rb"))
print(f"{a.name}: id {new_id}, module CGTools::{new_mod}, {changed} files updated.")
print("Next: write the description in src/%s.rb, replace the example action in main.rb, run tests/run_all.sh." % new_id)
