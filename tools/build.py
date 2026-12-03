#!/usr/bin/env python3
"""Package the extension in src/ into an installable .rbz.

    python3 tools/build.py            -> dist/<plugin_id>-<version>.rbz
    python3 tools/build.py --check    -> also syntax-check Ruby and JavaScript first
    python3 tools/build.py --release  -> also copy the .rbz into releases/

A .rbz is just a zip whose root holds the loader file (<plugin_id>.rb) and the
folder of the same name. The version comes from `ext.version = "x.y.z"` in the
loader, so bump it there (and anywhere else the README says) before building.
"""
import os
import re
import shutil
import subprocess
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "src")


def find_loader():
    loaders = [f for f in os.listdir(SRC) if f.endswith(".rb") and os.path.isdir(os.path.join(SRC, f[:-3]))]
    if len(loaders) != 1:
        sys.exit(f"Expected exactly one loader .rb next to a folder of the same name in src/, found: {loaders}")
    return loaders[0][:-3]


def version_of(plugin_id):
    text = open(os.path.join(SRC, plugin_id + ".rb"), encoding="utf-8").read()
    m = re.search(r'ext\.version\s*=\s*"([^"]+)"', text)
    if not m:
        sys.exit("Couldn't find ext.version in the loader")
    return m.group(1)


def files_of(plugin_id):
    out = [plugin_id + ".rb"]
    for root, dirs, files in os.walk(os.path.join(SRC, plugin_id)):
        dirs.sort()
        for f in sorted(files):
            if f.startswith(".") or f.endswith((".pyc", ".orig", ".bak")):
                continue
            out.append(os.path.relpath(os.path.join(root, f), SRC).replace(os.sep, "/"))
    return out


def check(files):
    ok = True
    ruby, node = shutil.which("ruby"), shutil.which("node")
    for f in files:
        p = os.path.join(SRC, f)
        if f.endswith(".rb") and ruby:
            r = subprocess.run([ruby, "-c", p], capture_output=True, text=True)
            if r.returncode:
                ok = False
                print(r.stderr or r.stdout)
        elif f.endswith(".js") and node:
            r = subprocess.run([node, "--check", p], capture_output=True, text=True)
            if r.returncode:
                ok = False
                print(r.stderr)
    if not ruby:
        print("note: ruby not found, Ruby files not syntax-checked")
    if not node:
        print("note: node not found, JavaScript files not syntax-checked")
    if not ok:
        sys.exit("Syntax errors - not building")
    print("syntax ok")


def main():
    plugin_id = find_loader()
    version = version_of(plugin_id)
    files = files_of(plugin_id)
    if "--check" in sys.argv:
        check(files)
    os.makedirs(os.path.join(ROOT, "dist"), exist_ok=True)
    out = os.path.join(ROOT, "dist", f"{plugin_id}-{version}.rbz")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for f in files:
            z.write(os.path.join(SRC, f), f)
    print(f"built {os.path.relpath(out, ROOT)} ({len(files)} files, {os.path.getsize(out):,} bytes)")
    if "--release" in sys.argv:
        os.makedirs(os.path.join(ROOT, "releases"), exist_ok=True)
        dst = os.path.join(ROOT, "releases", os.path.basename(out))
        shutil.copy2(out, dst)
        print(f"copied to {os.path.relpath(dst, ROOT)}")


if __name__ == "__main__":
    main()
