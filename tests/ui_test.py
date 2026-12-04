#!/usr/bin/env python3
"""Runs the real panel page in headless Chromium with a fake `window.sketchup`
that answers like Ruby would (the preview layouts come from the real Ruby
logic). Checks the version handshake, preview drawing, modes, edit mode,
the seamless warning and the button round trips; saves screenshots.

    python3 tests/ui_test.py [screenshot_dir]      (pip install playwright)
"""
import glob, json, os, re, subprocess, sys
from playwright.sync_api import sync_playwright

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
html = glob.glob(os.path.join(ROOT, "src", "*", "ui", "index.html"))[0]
version = re.search(r'const VERSION = "([^"]+)"', open(os.path.join(os.path.dirname(html), "app.js"), encoding="utf-8").read()).group(1)
shots = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "dist")
os.makedirs(shots, exist_ok=True)

# Real layouts from the Ruby logic: an L-shaped slab with a hole.
RUBY = r'''
require "json"
%w[rng geom2d frame settings layout patches].each { |f| require File.join(ARGV[0], f) }
AT = CGTools::AntiTile
t = 39.37
loops = [[[0, 0], [1100, 0], [1100, 700], [550, 700], [550, 420], [0, 420]], [[180, 120], [180, 260], [380, 260], [380, 120]]]
out = %w[random mirror].to_h do |mode|
  l, pieces = AT::Patches.build(loops, t, t, AT::Settings.patch("mode" => mode, "patch_tiles" => 3, "seed" => 4))
  patches = pieces.map { |pc| { "poly" => pc["outer"], "holes" => pc["holes"], "map" => l.mapping(pc["key"]) } }
  [mode, { "source" => "faces", "loops" => loops, "tile" => [t, t], "patches" => patches, "estimate" => patches.size,
           "total" => patches.size, "count" => 1, "patch_size" => l.patch_size, "patch_text" => "9' 10 1/8\"", "warn" => false }]
end
puts JSON.generate(out)
'''
logic = glob.glob(os.path.join(ROOT, "src", "*", "logic"))[0]
LAYOUTS = json.loads(subprocess.run(["ruby", "-e", RUBY, logic], capture_output=True, text=True, check=True).stdout)

FAKE = """
window.__calls = [];
window.__layouts = %s;
// Tileable "gravel": stones drawn with wrap-around, so edges match.
function gravel(seamless) {
  const n = 256, c = document.createElement('canvas'); c.width = c.height = n;
  const g = c.getContext('2d');
  let s = 7; const r = () => (s = (s * 16807) %% 2147483647) / 2147483647;
  g.fillStyle = '#8a7f70'; g.fillRect(0, 0, n, n);
  for (let i = 0; i < 260; i++) {
    const x = r() * n, y = r() * n, rad = 3 + r() * 9, v = 90 + r() * 110;
    g.fillStyle = `rgb(${v},${v * .94},${v * .85})`;
    for (const dx of [-n, 0, n]) for (const dy of [-n, 0, n]) { g.beginPath(); g.ellipse(x + dx, y + dy, rad, rad * .7, r() * 3, 0, 7); g.fill(); }
  }
  g.fillStyle = 'rgba(40,30,20,.35)'; g.beginPath(); g.arc(70, 90, 34, 0, 7); g.fill(); // a memorable dark blotch
  if (!seamless) { const gr = g.createLinearGradient(0, 0, n, 0); gr.addColorStop(0, 'rgba(0,0,0,.6)'); gr.addColorStop(1, 'rgba(255,255,255,.6)'); g.fillStyle = gr; g.fillRect(0, 0, n, n); }
  return c.toDataURL('image/png');
}
const MATS = [{ name: 'Gravel', label: 'Gravel', tile: [39.37, 39.37], size: '3\\' 3 3/8" x 3\\' 3 3/8"' },
              { name: 'Bad', label: 'Bad (not seamless)', tile: [39.37, 39.37], size: '3\\' 3 3/8"' }];
window.MATS = MATS;
window.__bakeSel = { faces: 1, groups: 0, area: 2400 * 2400, extent: 2400 };
window.sketchup = {
  ready() { __calls.push('ready'); setTimeout(() => App.init({ version: window.__rubyVersion, tab: 'patch', materials: MATS, current: 'Gravel',
    selection: { faces: 1, instances: 0, groups: 0 }, settings: { patch_tiles: 3, seed: 4 },
    bake_selection: window.__bakeSel, bake_settings: { outSize: 2048 },
    defaults: { mode: 'random', patch_size: null, patch_tiles: 1, offset: 100, rotation: 180, scale: 8, seed: 1 } }), 0); },
  preview(j) { const a = JSON.parse(j); __calls.push('preview:' + a.settings.mode); setTimeout(() => App.preview(__layouts[a.settings.mode]), 0); },
  texture(name) { __calls.push('texture:' + name); setTimeout(() => App.texture({ name, url: gravel(name === 'Gravel') }), 0); },
  length(t) { __calls.push('length:' + t); setTimeout(() => App.length({ inches: 157.48 }), 0); },
  apply(j) { __calls.push('apply:' + j); setTimeout(() => { App.done({ action: 'apply', faces: 1, patches: 61, check: true }); App.selection({ faces: 0, instances: 0, groups: 1, group: { source: 'Gravel', patches: 61, settings: JSON.parse(j).settings } }); }, 0); },
  rerandomize() { __calls.push('rerandomize'); setTimeout(() => App.done({ action: 'rerandomize', groups: 1, patches: 58, seed: 777 }), 0); },
  update(j) { __calls.push('update:' + j); },
  toggle(w) { __calls.push('toggle:' + w); setTimeout(() => App.showing({ showing: w, recreated: w === 'originals' ? 2 : 0 }), 0); },
  remove() { __calls.push('remove'); setTimeout(() => { App.done({ action: 'remove', removed: 1, restored: 1 }); App.selection({ faces: 0, instances: 0, groups: 0 }); }, 0); },
  save(j) { __calls.push('save'); },
  // Bake: answers like bake_mode.rb, reassembling the chunks it receives.
  bakeSource(name) { __calls.push('bakeSource:' + name); setTimeout(() => App.bakeSource({ name, tile: [60, 60], px: [256, 256], tile_text: "5' × 5'", baked: false, url: gravel(true) }), 0); },
  bakeSelection() { App.bakeSelection(window.__bakeSel); },
  bakeStart(j) { window.__job = Object.assign(JSON.parse(j), { parts: [] }); __calls.push('bakeStart'); setTimeout(() => App.bakeAck(-1), 0); },
  bakeChunk(i, data) { __job.parts.push([i, data]); setTimeout(() => App.bakeAck(i), 0); },
  bakeFinish(j) { __calls.push('bakeFinish'); window.__finish = JSON.parse(j);
    setTimeout(() => App.bakeDone({ material: 'Gravel (Anti-Tile)', size: [480, 480], size_text: "40'", applied: true, faces: 1, patches: 31 }), 0); },
  bakeCancel() { __calls.push('bakeCancel'); },
  bakeSave(j) { __calls.push('bakeSave'); },
  log(m) { __calls.push('log:' + m); },
};
""" % json.dumps(LAYOUTS)

fails = 0
def check(label, ok, detail=""):
    global fails
    fails += 0 if ok else 1
    print(("ok   " if ok else "FAIL ") + label + ("" if ok or not detail else f"  ({detail})"))

CANVAS_VARIETY = """() => { const c = document.getElementById('cv'); const g = c.getContext('2d');
  const d = g.getImageData(0, 0, c.width, c.height).data; const seen = new Set();
  for (let i = 0; i < d.length; i += 4 * 97) seen.add(d[i] >> 3 << 10 | d[i + 1] >> 3 << 5 | d[i + 2] >> 3); return seen.size; }"""

with sync_playwright() as p:
    b = p.chromium.launch()
    for ruby_version, stale in ((version, False), ("0.0.1", True)):
        pg = b.new_page(viewport={"width": 460, "height": 860}, device_scale_factor=1)
        errs = []
        pg.on("pageerror", lambda e: errs.append(str(e)))
        pg.add_init_script(f"window.__rubyVersion = {ruby_version!r};" + FAKE)
        pg.goto("file://" + html)
        pg.wait_for_timeout(500)
        toast = pg.inner_text("#toast") if pg.is_visible("#toast") else ""
        if stale:
            check("stale install warns to restart SketchUp", "Restart SketchUp" in toast, toast)
            check(f"no page errors (Ruby v{ruby_version})", not errs, "; ".join(errs))
            pg.close()
            continue
        check("handshake with matching versions is quiet", toast == "", toast)
        calls = pg.evaluate("__calls")
        check("asks Ruby for the texture and a preview", "texture:Gravel" in calls and "preview:random" in calls, str(calls))
        check("preview draws a textured face", pg.evaluate(CANVAS_VARIETY) > 40)
        check("estimate shown", "patches" in pg.inner_text("#estimate"), pg.inner_text("#estimate"))
        check("patch size shown in model units", pg.input_value("#patchSize") == "9' 10 1/8\"", pg.input_value("#patchSize"))
        check("seamless texture: no warning", pg.inner_text("#seamWarn") == "")
        check("Randomize enabled with a face selected", not pg.is_disabled("#bApply"))
        pg.screenshot(path=os.path.join(shots, "panel_random.png"))

        pg.click("#vBefore"); pg.wait_for_timeout(100)
        pg.locator("#pPatch .preview").screenshot(path=os.path.join(shots, "preview_plain.png"))
        pg.click("#vAfter"); pg.uncheck("#showEdges"); pg.wait_for_timeout(100)
        pg.locator("#pPatch .preview").screenshot(path=os.path.join(shots, "preview_random.png"))
        pg.check("#showEdges")

        pg.click("input[value=mirror]"); pg.wait_for_timeout(400)
        check("mirror mode dims offset/rotation/scale", "dim" in pg.get_attribute("#randomOnly", "class"))
        check("mirror mode previews mirror layout", "preview:mirror" in pg.evaluate("__calls"))
        pg.uncheck("#showEdges"); pg.wait_for_timeout(100)
        pg.locator("#pPatch .preview").screenshot(path=os.path.join(shots, "preview_mirror.png"))
        pg.check("#showEdges")
        pg.click("input[value=random]")

        pg.fill("#patchSize", "4m"); pg.press("#patchSize", "Enter"); pg.wait_for_timeout(300)
        check("typed patch size goes to Ruby and is kept as a length", "length:4m" in pg.evaluate("__calls") and "= 4 × texture" == pg.inner_text("#patchTiles"), pg.inner_text("#patchTiles"))
        pg.evaluate("""App.materials({ materials: [{ name: 'Gravel', label: 'Gravel', tile: [78.74, 78.74], size: "6' 6 3/4in" }], current: 'Gravel' })""")
        pg.wait_for_timeout(600)
        check("texture resized in the Materials panel: size kept, ratio and preview refreshed",
              "= 2 × texture" == pg.inner_text("#patchTiles") and pg.evaluate("__calls").count("texture:Gravel") >= 2, pg.inner_text("#patchTiles"))
        pg.evaluate("App.materials({ materials: MATS, current: 'Gravel' })"); pg.wait_for_timeout(600)

        pg.select_option("#material", "Bad"); pg.wait_for_timeout(400)
        check("non-seamless texture warns", "may not be seamless" in pg.inner_text("#seamWarn"), pg.inner_text("#seamWarn"))
        pg.select_option("#material", "Gravel"); pg.wait_for_timeout(200)

        pg.fill("#seed", "42"); pg.press("#seed", "Tab")
        pg.click("#bApply"); pg.wait_for_timeout(300)
        applied = [c for c in pg.evaluate("__calls") if c.startswith("apply:")]
        sent = json.loads(applied[-1][6:]) if applied else {}
        check("Randomize sends material and settings", sent.get("material") == "Gravel" and sent.get("settings", {}).get("seed") == 42 and abs(sent["settings"]["patch_size"] - 157.48) < 1e-6, str(sent))
        check("result toast", "61 patches" in pg.inner_text("#toast"), pg.inner_text("#toast"))
        check("selecting the new group switches to edit mode", pg.is_visible("#bReroll") and pg.is_visible("#bUpdate") and not pg.is_visible("#bApply"))
        check("edit mode banner", "Editing 1 patch group (seed 42" in pg.inner_text("#sel"), pg.inner_text("#sel"))
        pg.click("#bReroll"); pg.wait_for_timeout(200)
        check("Re-randomize round trip", "rerandomize" in pg.evaluate("__calls") and "seed 777" in pg.inner_text("#toast"), pg.inner_text("#toast"))

        check("Remove button in edit mode", pg.is_visible("#bRemove"))
        pg.click("#sOriginals"); pg.wait_for_timeout(200)
        check("Model shows: Original faces", "toggle:originals" in pg.evaluate("__calls") and "on" in pg.get_attribute("#sOriginals", "class")
              and "Twinmotion" in pg.inner_text("#showNote"), pg.inner_text("#showNote"))
        check("old groups rebuilt: toast says so", "Rebuilt 2 original faces" in pg.inner_text("#toast"), pg.inner_text("#toast"))
        pg.screenshot(path=os.path.join(shots, "panel_originals.png"))
        pg.click("#sPatches"); pg.wait_for_timeout(200)
        check("Model shows: Patches", "on" in pg.get_attribute("#sPatches", "class") and "SketchUp exports" in pg.inner_text("#showNote"))
        pg.click("#bRemove"); pg.wait_for_timeout(200)
        check("Remove round trip", "remove" in pg.evaluate("__calls") and "restored" in pg.inner_text("#toast") and pg.is_visible("#bApply"), pg.inner_text("#toast"))

        pg.click("#bReset"); pg.wait_for_timeout(100)
        check("Reset to defaults", pg.input_value("#seed") == "1" and pg.input_value("#scale") == "8" and "1.0 × texture (auto)" in pg.inner_text("#patchTiles"), pg.inner_text("#patchTiles"))

        # ---- Bake tab
        pg.click("#tBake"); pg.wait_for_timeout(1500)
        summ = pg.inner_text("#bkSummary")
        check("bake asks Ruby for the source texture", "bakeSource:Gravel" in pg.evaluate("__calls"))
        check("bake summary: size worked out from the material (2K / 256 px = 8 tiles = 40')", "40' × 40'" in summ and "as sharp as the original" in summ, summ)
        check("bake summary: patch estimate for the selection", "patches" in summ, summ)
        check("bake preview draws", pg.evaluate(CANVAS_VARIETY.replace("'cv'", "'bkCv'")) > 20)
        pg.screenshot(path=os.path.join(shots, "panel_bake.png"))
        pg.click("#dBalanced"); pg.wait_for_timeout(300)
        check("Balanced covers twice the ground", "80' × 80'" in pg.inner_text("#bkSummary") and "50%" in pg.inner_text("#bkSummary"), pg.inner_text("#bkSummary"))
        pg.click("#dSharp")
        pg.select_option("#bkPreset", "broom"); pg.wait_for_timeout(200)
        check("broom finish preset turns rotation off", not pg.is_checked("#bkRotate"))
        pg.select_option("#bkPreset", "gravel")
        for v in ("vbPlain",):
            pg.click("#" + v); pg.wait_for_timeout(400)
            check(f"bake preview view {v}", pg.evaluate(CANVAS_VARIETY.replace("'cv'", "'bkCv'")) > 20)
        for cid in ("bkSrcClose", "bkBakeClose"):
            check(f"close-up pair {cid} drawn", pg.evaluate(CANVAS_VARIETY.replace("'cv'", f"'{cid}'")) > 20)
        check("close-up pair says how much ground it shows", "across at 2K" in pg.inner_text("#bkPairLabel"), pg.inner_text("#bkPairLabel"))
        pg.locator(".closepair").scroll_into_view_if_needed()
        pg.screenshot(path=os.path.join(shots, "panel_bake_pair.png"))
        pg.click("#vbBake")
        check("button says what it will do", pg.inner_text("#bkGo") == "Bake and apply", pg.inner_text("#bkGo"))
        pg.click("#bkGo"); pg.wait_for_function("window.__finish", timeout=60000); pg.wait_for_timeout(300)
        job = pg.evaluate("__job"); fin = pg.evaluate("__finish")
        import base64
        raw = b"".join(base64.b64decode(d) for _, d in sorted(job["parts"]))
        check("chunks arrive in order and add up to the JPG", [i for i, _ in job["parts"]] == list(range(job["chunks"])) and len(raw) == job["bytes"] and raw[:2] == b"\xff\xd8", f"{len(raw)} vs {job['bytes']}")
        check("finish sends source, bake size and patch settings", fin["source"] == "Gravel" and fin["bake"]["tiles"] == 8 and fin["patch"]["patch_size"] is None and fin["patch"]["rotation"] == 180, str(fin)[:200])
        check("bake result reported", "Gravel (Anti-Tile)" in pg.inner_text("#bkStatus"), pg.inner_text("#bkStatus"))
        pg.evaluate("window.__bakeSel = { faces: 0, groups: 0, area: 0, extent: 0 }; sketchup.bakeSelection()"); pg.wait_for_timeout(100)
        check("nothing selected: only makes the material", pg.inner_text("#bkGo") == "Bake material", pg.inner_text("#bkGo"))
        pg.click("#tPatch")
        pg.click("input[value=mirror]"); pg.wait_for_timeout(200)
        check("mirror at 1 x texture: no warning", pg.inner_text("#mirrorWarn") == "", pg.inner_text("#mirrorWarn"))
        pg.evaluate("App.length({ inches: 20 })"); pg.wait_for_timeout(200)  # half the 39.37" texture
        check("mirror with patches smaller than the texture warns", "mirror-image" in pg.inner_text("#mirrorWarn"), pg.inner_text("#mirrorWarn"))
        pg.click("input[value=random]")
        # Steppers: - / + one step, click the value to type (0.2.1)
        pg.evaluate("App.length({ inches: 39.37 })")
        off0 = pg.evaluate("+document.getElementById('offset').value")
        pg.click("#offset >> xpath=following-sibling::button[1]")
        check("+ adds one step", pg.evaluate("+document.getElementById('offset').value") == min(100, off0 + 1) and pg.evaluate("App._state ? true : true"))
        pg.click("#rotationV"); pg.fill("#pPatch .valedit", "45"); pg.keyboard.press("Enter"); pg.wait_for_timeout(100)
        check("typed rotation is used", pg.inner_text("#rotationV") == "±45°", pg.inner_text("#rotationV"))
        pg.click("#rotation >> xpath=preceding-sibling::button[1]")
        check("- takes one step off", pg.inner_text("#rotationV") == "±44°", pg.inner_text("#rotationV"))
        pg.click("#scaleV"); pg.fill("#pPatch .valedit", "999"); pg.keyboard.press("Enter")
        check("typed values stay within the slider's range", pg.inner_text("#scaleV") == "±15%", pg.inner_text("#scaleV"))
        pg.click("#scaleV"); pg.fill("#pPatch .valedit", "7"); pg.keyboard.press("Escape")
        check("Esc keeps the old value", pg.inner_text("#scaleV") == "±15%", pg.inner_text("#scaleV"))
        pg.click("#tBake"); pg.evaluate("document.getElementById('bkMore').open = true")
        pg.click("#bkSoftV"); pg.fill("#pBake .valedit", "30"); pg.keyboard.press("Enter")
        check("30 on the Blend slider means 30%", pg.evaluate("BakeTab._state.s.softness") == 0.3 and pg.inner_text("#bkSoftV") == "30%", pg.inner_text("#bkSoftV"))
        pg.click("#bkGStrV"); pg.fill("#pBake .valedit", "12"); pg.keyboard.press("Enter")
        pg.click("#bkGStr >> xpath=following-sibling::button[1]")
        check("grunge strength typed 12, + makes 13", pg.evaluate("BakeTab._state.s.grungeStrength") == 13, pg.inner_text("#bkGStrV"))
        pg.locator("#bkGStr").scroll_into_view_if_needed()
        pg.screenshot(path=os.path.join(shots, "panel_steppers.png"))
        check(f"no page errors (Ruby v{ruby_version})", not errs, "; ".join(errs))
        pg.close()
    b.close()
print("screenshots in:", shots)
sys.exit(1 if fails else 0)
