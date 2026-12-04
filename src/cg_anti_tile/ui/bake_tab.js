/* Anti-Tile panel - Bake tab. Uses AntiTileBake (bake.js) for the image work;
   app.js routes Ruby's answers here (App.bakeSource, bakeSelection, bakeAck,
   bakeDone) and calls BakeTab.init / materials / failed / show.

   No maths for the user: the texture size comes from the material, and the
   bake covers as many copies of it as an 8K (or 4K/2K) image can hold while
   staying as sharp as the original ("Sharp"), or twice that ("Balanced").
   The patches that carry the bake are the bake's own size. */
(function () {
  "use strict";
  const B = window.AntiTileBake;
  let ctx = null; // { call, toast, $ }
  const $ = (id) => document.getElementById(id);

  // Starting points per surface: how the bake blends. Variation and grunge
  // stay where the user put them (off by default).
  const PRESETS = {
    gravel: { cell: 0.8, softness: 0.25, rotate: true },
    dirt: { cell: 0.7, softness: 0.35, rotate: true },
    grass: { cell: 0.6, softness: 0.45, rotate: true },
    asphalt: { cell: 0.8, softness: 0.3, rotate: true },
    broom: { cell: 0.9, softness: 0.3, rotate: false },
    slab: { cell: 0.8, softness: 0.35, rotate: true },
  };
  const DEFAULTS = Object.assign({ preset: "gravel", detail: "sharp", outSize: 8192, seed: 1, brightness: 0, tint: 0, varSizeFt: 8,
    grunge: 0, grungeStrength: 40, grungeSizeFt: 6, grungeColor: "#5c4d3d" }, PRESETS.gravel);

  const T = {
    s: Object.assign({}, DEFAULTS), materials: [], material: null, src: null, img: null, data: null, models: {},
    sel: { faces: 0, groups: 0, area: 0, extent: 0 }, view: "bake", preview: null, previewKey: null,
    busy: false, job: null, pending: null,
  };

  // ------------------------------------------------------------ helpers
  function len(inches) { // feet-inches with 1/16" fractions
    let x = Math.round(inches * 16) / 16, f = Math.floor(x / 12 + 1e-9); x -= f * 12;
    const whole = Math.floor(x + 1e-9), frac = Math.round((x - whole) * 16);
    let fr = "";
    if (frac) { let n = frac, d = 16; while (n % 2 === 0) { n /= 2; d /= 2; } fr = (whole ? " " : "") + n + "/" + d; }
    const inch = whole || frac ? (whole || "") + fr + '"' : "";
    return (f ? f + "'" : "") + (f && inch ? " " : "") + inch || "0\"";
  }
  const hexRGB = (h) => [1, 3, 5].map((i) => parseInt(h.substr(i, 2), 16) / 255);
  const pause = () => new Promise((r) => setTimeout(r, 0));
  function canvas(w, h) { const c = document.createElement("canvas"); c.width = w; c.height = h; return c; }
  function downscale(img, w, h) {
    let cur = img, cw = img.width, ch = img.height;
    while (cw / 2 >= w && ch / 2 >= h) {
      const n = canvas(Math.max(1, Math.round(cw / 2)), Math.max(1, Math.round(ch / 2))), g = n.getContext("2d");
      g.imageSmoothingQuality = "high"; g.drawImage(cur, 0, 0, n.width, n.height); cur = n; cw = n.width; ch = n.height;
    }
    const out = canvas(Math.max(1, Math.round(w)), Math.max(1, Math.round(h))), g = out.getContext("2d");
    g.imageSmoothingQuality = "high"; g.drawImage(cur, 0, 0, out.width, out.height);
    return out;
  }

  // ------------------------------------------------------------ sizes
  // Copies of the texture across the bake: as many as the output can hold at
  // the original's sharpness (Sharp) or twice that (Balanced), 2..64.
  function tiles() {
    if (!T.src) return 8;
    const per = Math.max(T.src.px[0], 1), base = Math.max(2, Math.min(64, Math.round(T.s.outSize / per)));
    return Math.min(64, T.s.detail === "balanced" ? base * 2 : base);
  }
  function bakeIn() { const t = tiles(); return T.src ? [T.src.tile[0] * t, T.src.tile[1] * t] : [0, 0]; }
  function sharpness() { return T.src ? Math.min(1, T.s.outSize / (tiles() * T.src.px[0])) : 1; }
  function opts() {
    const s = T.s;
    return { tiles: tiles(), tileFt: T.src ? T.src.tile[0] / 12 : 5, cell: s.cell, softness: s.softness, rotate: s.rotate, seed: s.seed,
             brightness: s.brightness / 100, tint: s.tint / 100, varSizeFt: s.varSizeFt, grunge: s.grunge / 100,
             grungeStrength: s.grungeStrength / 100, grungeSizeFt: s.grungeSizeFt, grungeColor: hexRGB(s.grungeColor) };
  }
  function patchSettings() {
    return { mode: "random", patch_size: null, patch_tiles: 1, offset: 100, rotation: T.s.rotate ? 180 : 0, scale: 0, seed: T.s.seed };
  }
  const model = (size) => B.modelFor(T.data, size, tiles(), T.models);

  // ------------------------------------------------------------ form
  function fillMaterials() {
    const sel = $("bkMaterial");
    sel.innerHTML = "";
    if (!T.materials.length) sel.appendChild(new Option("(no textured materials in this model)", ""));
    T.materials.forEach((m) => sel.appendChild(new Option(m.label, m.name)));
    if (T.material && !T.materials.some((m) => m.name === T.material)) T.material = null;
    if (!T.material && T.materials.length) T.material = T.materials[0].name;
    sel.value = T.material || "";
  }
  function requestSource() {
    if (!T.material) { T.src = null; showAll(); return; }
    if (T.src && T.src.name === T.material && T.data) return;
    T.src = null; T.data = null; T.models = {}; T.previewKey = T.pairKey = null;
    $("bkTile").textContent = "Reading the texture...";
    ctx.call("bakeSource", T.material);
  }

  function showForm() {
    const s = T.s;
    $("bkPreset").value = s.preset; $("bkOut").value = String(s.outSize);
    $("dSharp").classList.toggle("on", s.detail !== "balanced"); $("dBalanced").classList.toggle("on", s.detail === "balanced");
    const set = (id, v, label) => { $(id).value = v; if (label !== undefined) $(id + "V").textContent = label; };
    set("bkCell", s.cell, (+s.cell).toFixed(2)); set("bkSoft", s.softness, Math.round(s.softness * 100) + "%");
    $("bkRotate").checked = !!s.rotate; $("bkSeed").value = s.seed;
    set("bkBri", s.brightness, "±" + s.brightness + "%"); set("bkTint", s.tint, "±" + s.tint + "%"); set("bkVar", s.varSizeFt, s.varSizeFt + "'");
    set("bkGrunge", s.grunge, s.grunge + "%"); set("bkGStr", s.grungeStrength, s.grungeStrength + "%"); set("bkGSize", s.grungeSizeFt, s.grungeSizeFt + "'");
    $("bkGColor").value = s.grungeColor;
  }

  function showSelection() {
    const x = T.sel;
    $("bkSel").textContent = x.groups ? `${x.groups} patch group${x.groups === 1 ? "" : "s"} selected: the bake replaces their material.`
      : x.faces ? `${x.faces} face${x.faces === 1 ? "" : "s"} selected.`
      : "Nothing selected: Bake only makes the material.";
    $("bkGo").textContent = x.groups || x.faces ? "Bake and apply" : "Bake material";
  }

  function showSummary() {
    const el = $("bkSummary");
    if (!T.src) { el.textContent = T.material ? "" : "Pick a material with a texture."; return; }
    const [bw, bh] = bakeIn(), r = sharpness();
    const parts = [`Bake covers <b>${len(bw)} × ${len(bh)}</b>`,
      r > 0.97 ? "as sharp as the original" : `${Math.round(r * 100)}% of the original's sharpness`];
    if (T.sel.area > 0) {
      const n = Math.max(1, Math.round(T.sel.area / (bw * bh) * 1.3));
      parts.push(`about <b>${n} patch${n === 1 ? "" : "es"}</b> on the selection`);
    }
    if (T.bytesPerPx) parts.push(`≈ ${Math.max(1, Math.round(T.bytesPerPx * T.s.outSize * T.s.outSize / 1048576))} MB`);
    el.innerHTML = parts.join(" · ");
    $("bkTile").textContent = `Texture ${T.src.tile_text}, ${T.src.px[0]} × ${T.src.px[1]} px` + (T.src.baked ? " (this is already a baked material)" : "");
  }

  function updateButton() { $("bkGo").disabled = T.busy || !T.data; }

  function showAll() { showForm(); showSelection(); showSummary(); updateButton(); schedule(); }

  // ------------------------------------------------------------ preview
  let timer = 0;
  function schedule() { clearTimeout(timer); timer = setTimeout(draw, 120); }
  const bakeKey = () => JSON.stringify([T.material, opts()]);

  function draw() {
    if (!$("pBake").classList.contains("on")) return;
    const cv = $("bkCv"), W = cv.clientWidth || 400, H = cv.clientHeight || 300;
    cv.width = W; cv.height = H;
    const g = cv.getContext("2d");
    g.fillStyle = "#2b2f36"; g.fillRect(0, 0, W, H);
    drawPair();
    if (!T.data) { $("bkTag").textContent = T.material ? "Loading texture..." : ""; return; }
    const key = bakeKey();
    if (T.previewKey !== key) {
      const P = tiles() > 12 ? 1024 : 512, pl = B.plan(model(P), opts(), P), c = canvas(P, P), cg = c.getContext("2d"), id = cg.createImageData(P, P);
      B.bakeRect(pl, 0, 0, P, P, id.data); cg.putImageData(id, 0, 0);
      T.preview = c; T.previewKey = key;
      c.toBlob((b) => { if (b) { T.bytesPerPx = b.size / (P * P) * 0.85; showSummary(); } }, "image/jpeg", 0.92);
    }
    const [bw] = bakeIn(), area = Math.max(T.sel.extent || 2400, bw * 1.5); // inches shown across
    const px = W / area;
    if (T.view === "plain") {
      tileFill(g, T.img, T.src.tile[0] * px, W, H);
      $("bkTag").textContent = `Plain repeat, ${len(area)} across: repeats every ${len(T.src.tile[0])}`;
    } else {
      drawPatched(g, bw * px, W, H);
      $("bkTag").textContent = `Anti-Tile, ${len(area)} across: bake on ${len(bw)} patches (approximate shapes)`;
    }
  }
  function tileFill(g, img, tilePx, W, H) {
    const n = Math.max(1, Math.ceil(tilePx)), t = downscale(img, n, n), pat = g.createPattern(t, "repeat");
    pat.setTransform(new DOMMatrix().scale(tilePx / n));
    g.fillStyle = pat; g.fillRect(0, 0, W, H);
  }
  // Like the real result: the bake on patches of its own size, each moved
  // (and turned, unless Rotate is off). Squares here; SketchUp's are irregular.
  function drawPatched(g, cell, W, H) {
    const n = Math.max(1, Math.ceil(cell)), t = downscale(T.preview, n, n), seed = T.s.seed;
    for (let j = 0; j * cell < H; j++) for (let i = 0; i * cell < W; i++) {
      const pat = g.createPattern(t, "repeat");
      const a = T.s.rotate ? B.float(seed, i, j, 2) * Math.PI * 2 : 0;
      pat.setTransform(new DOMMatrix().translate((i + 0.5) * cell, (j + 0.5) * cell).rotate(a * 180 / Math.PI)
        .translate(B.float(seed, i, j, 0) * cell, B.float(seed, i, j, 1) * cell).scale(cell / n));
      g.fillStyle = pat; g.fillRect(i * cell, j * cell, Math.ceil(cell) + 1, Math.ceil(cell) + 1);
    }
  }
  // w x h pixels of the full-size bake, centred on its corner (where it
  // repeats, so a seam would show); rows/columns wrap around the bake edge.
  function repeatCrop(N, w, h) {
    const pl = B.plan(model(N), opts(), N), id = new ImageData(w, h);
    const x0 = N - Math.floor(w / 2), y0 = N - Math.floor(h / 2);
    const part = (sx, sy, pw, ph, dx, dy) => { if (pw <= 0 || ph <= 0) return; const p = new ImageData(pw, ph); B.bakeRect(pl, sx, sy, pw, ph, p.data);
      for (let y = 0; y < ph; y++) id.data.set(p.data.subarray(y * pw * 4, (y + 1) * pw * 4), ((dy + y) * w + dx) * 4); };
    const wl = N - x0, ht = N - y0;
    part(x0, y0, wl, ht, 0, 0); part(0, y0, w - wl, ht, wl, 0); part(x0, 0, wl, h - ht, 0, ht); part(0, 0, w - wl, h - ht, wl, ht);
    return id;
  }
  // Small Source | Bake pair under the preview, always shown (like the test
  // page): 1:1 pixels of the full-size bake, the source at the same scale.
  function drawPair() {
    const sv = $("bkSrcClose"), bv = $("bkBakeClose"), C = sv.width;
    const clear = (c) => { const g = c.getContext("2d"); g.fillStyle = "#2b2f36"; g.fillRect(0, 0, C, C); };
    if (!T.data || !T.src) { clear(sv); clear(bv); $("bkPairLabel").textContent = ""; return; }
    const N = T.s.outSize, ppi = N / bakeIn()[0];
    const key = bakeKey() + N;
    if (T.pairKey !== key) { T.pairImg = repeatCrop(N, C, C); T.pairKey = key; }
    bv.getContext("2d").putImageData(T.pairImg, 0, 0);
    const g = sv.getContext("2d"), pat = g.createPattern(T.img, "repeat");
    pat.setTransform(new DOMMatrix().scale(ppi / (T.src.px[0] / T.src.tile[0])));
    g.imageSmoothingQuality = "high"; g.fillStyle = pat; g.fillRect(0, 0, C, C);
    $("bkPairLabel").textContent = `about ${len(C / ppi)} across at ${N / 1024}K; the middle is where the bake repeats`;
  }

  // ------------------------------------------------------------ bake + send
  const CHUNK = 1536 * 1024; // raw bytes per chunk (~2 MB base64)

  async function go() {
    if (T.busy || !T.data) return;
    T.busy = true; updateButton();
    const N = T.s.outSize, strip = 256, prog = $("bkProg");
    prog.hidden = false; prog.value = 0;
    const t0 = performance.now();
    try {
      const pl = B.plan(model(N), opts(), N), c = canvas(N, N), g = c.getContext("2d");
      for (let y = 0; y < N; y += strip) {
        const h = Math.min(strip, N - y), id = new ImageData(N, h);
        B.bakeRect(pl, 0, y, N, h, id.data); g.putImageData(id, 0, y);
        prog.value = (y + h) / N * 0.85;
        $("bkStatus").textContent = `Baking ${N >= 1024 ? N / 1024 + "K" : N}... ${Math.round((y + h) / N * 100)}%`;
        await pause();
      }
      $("bkStatus").textContent = "Saving the image...";
      await pause();
      const blob = await new Promise((r) => c.toBlob(r, "image/jpeg", 0.92));
      if (!blob) throw new Error("the browser couldn't save an image this big - try 4K");
      const chunks = Math.ceil(blob.size / CHUNK);
      T.job = { blob, chunks, secs: (performance.now() - t0) / 1000 };
      $("bkStatus").textContent = `Sending to SketchUp (${(blob.size / 1048576).toFixed(1)} MB)...`;
      ctx.call("bakeStart", JSON.stringify({ bytes: blob.size, chunks }));
    } catch (e) {
      failed(`Bake failed: ${e.message}`);
    }
  }
  function readChunk(blob, i) {
    return new Promise((res, rej) => {
      const r = new FileReader();
      r.onload = () => res(String(r.result).split(",")[1] || "");
      r.onerror = () => rej(r.error);
      r.readAsDataURL(blob.slice(i * CHUNK, Math.min(blob.size, (i + 1) * CHUNK)));
    });
  }
  // Ruby acks each part (-1 = ready); only then is the next one sent.
  async function ack(i) {
    const j = T.job;
    if (!j) return;
    const next = i + 1;
    $("bkProg").value = 0.85 + 0.15 * next / j.chunks;
    if (next < j.chunks) { ctx.call("bakeChunk", next, await readChunk(j.blob, next)); return; }
    $("bkStatus").textContent = "Making the material...";
    const [bw, bh] = bakeIn();
    ctx.call("bakeFinish", JSON.stringify({ source: T.material, bake: Object.assign(opts(), { outSize: T.s.outSize, preset: T.s.preset, detail: T.s.detail, size: [bw, bh] }), patch: patchSettings() }));
  }
  function done(r) {
    const secs = T.job ? T.job.secs : 0;
    T.job = null; T.busy = false; $("bkProg").hidden = true; updateButton();
    const what = r.applied ? (r.groups ? ` and put on ${r.groups} patch group${r.groups === 1 ? "" : "s"}` : ` and put on ${r.faces} face${r.faces === 1 ? "" : "s"}`) + ` (${r.patches} patches)` : "";
    $("bkStatus").textContent = `Made "${r.material}" (${r.size_text} square)${what}. Bake took ${secs.toFixed(0)} s.`;
    ctx.toast(`Made "${r.material}"${what}.`, false, 6000);
  }
  function failed(msg) {
    if (T.job || T.busy) ctx.call("bakeCancel");
    T.job = null; T.busy = false; $("bkProg").hidden = true; updateButton();
    if (msg) { $("bkStatus").textContent = msg; ctx.toast(msg, true, 9000); }
  }

  // ------------------------------------------------------------ events
  const saveSettings = (() => { let t; return () => { clearTimeout(t); t = setTimeout(() => ctx.call("bakeSave", JSON.stringify(T.s)), 800); }; })();
  function changed() { showAll(); saveSettings(); }

  function wire() {
    $("bkMaterial").addEventListener("change", (e) => { T.material = e.target.value; requestSource(); showAll(); });
    $("bkPreset").addEventListener("change", (e) => { T.s.preset = e.target.value; Object.assign(T.s, PRESETS[T.s.preset]); changed(); });
    $("bkOut").addEventListener("change", (e) => { T.s.outSize = +e.target.value; changed(); });
    $("dSharp").addEventListener("click", () => { T.s.detail = "sharp"; changed(); });
    $("dBalanced").addEventListener("click", () => { T.s.detail = "balanced"; changed(); });
    const num = { bkCell: "cell", bkSoft: "softness", bkBri: "brightness", bkTint: "tint", bkVar: "varSizeFt", bkGrunge: "grunge", bkGStr: "grungeStrength", bkGSize: "grungeSizeFt" };
    Object.entries(num).forEach(([id, k]) => $(id).addEventListener("input", (e) => { T.s[k] = +e.target.value; changed(); }));
    $("bkRotate").addEventListener("change", (e) => { T.s.rotate = e.target.checked; changed(); });
    $("bkSeed").addEventListener("change", (e) => { T.s.seed = Math.abs(parseInt(e.target.value, 10) || 0); changed(); });
    $("bkDice").addEventListener("click", () => { T.s.seed = 1 + Math.floor(Math.random() * 999999); changed(); });
    $("bkGColor").addEventListener("input", (e) => { T.s.grungeColor = e.target.value; changed(); });
    $("bkReset").addEventListener("click", () => { T.s = Object.assign({}, DEFAULTS); changed(); ctx.toast("Bake settings reset to defaults"); });
    $("bkGo").addEventListener("click", go);
    [["vbBake", "bake"], ["vbPlain", "plain"]].forEach(([id, v]) => $(id).addEventListener("click", () => {
      T.view = v; ["vbBake", "vbPlain"].forEach((x) => $(x).classList.toggle("on", x === id)); draw();
    }));
    window.addEventListener("resize", schedule);
  }

  window.BakeTab = {
    init(state, c) {
      ctx = c;
      T.s = Object.assign({}, DEFAULTS, state.bake_settings || {});
      T.sel = state.bake_selection || T.sel;
      T.materials = state.materials || []; T.material = state.current;
      wire(); fillMaterials(); showAll();
      if (state.tab === "bake") requestSource();
    },
    show() { requestSource(); showAll(); },
    materials(list, current) {
      const before = T.materials.find((m) => m.name === T.material);
      T.materials = list || [];
      if (current && !T.busy) T.material = current;
      fillMaterials();
      const now = T.materials.find((m) => m.name === T.material);
      // resized or changed in the Materials panel: read it again
      if (before && now && JSON.stringify(before) !== JSON.stringify(now)) T.src = null;
      if ($("pBake").classList.contains("on")) requestSource();
      showAll();
    },
    source(d) {
      if (d.name !== T.material) return;
      if (d.error || !d.url) { T.src = null; $("bkTile").textContent = d.error || "Couldn't read this texture."; showAll(); return; }
      const im = new Image();
      im.onload = () => {
        const c = canvas(im.width, im.height), g = c.getContext("2d");
        g.drawImage(im, 0, 0);
        T.src = d; T.img = c; T.data = g.getImageData(0, 0, im.width, im.height); T.models = {}; T.previewKey = T.pairKey = null;
        showAll();
      };
      im.src = d.url;
    },
    selection(d) { T.sel = d; showSelection(); showSummary(); schedule(); },
    ack, done, failed,
    _state: T, // for tests
  };
})();
