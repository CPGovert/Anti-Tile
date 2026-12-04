/* Anti-Tile panel. Talks to Ruby through window.sketchup (HtmlDialog callbacks);
   Ruby answers by calling App.<fn>(data). */
(function () {
  "use strict";
  const VERSION = "0.2.1"; // keep in step with main.rb VERSION and the loader's ext.version
  const $ = (id) => document.getElementById(id);
  const SU = typeof window.sketchup !== "undefined";

  const S = {
    materials: [], material: null, settings: null, defaults: null,
    selection: { faces: 0, instances: 0, groups: 0 }, groupKey: null,
    preview: null, images: {}, before: false, edges: true, busy: false,
  };

  let toastTimer = null;
  function toast(msg, warn, ms) {
    const t = $("toast");
    t.textContent = msg;
    t.className = warn ? "warn" : "";
    t.style.display = "block";
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => (t.style.display = "none"), ms || 3500);
  }

  // Call a Ruby callback. A missing callback almost always means SketchUp is
  // still running an older install: say so instead of doing nothing.
  function call(name, ...args) {
    if (!SU) return toast("This runs inside SketchUp", true);
    if (typeof window.sketchup[name] !== "function") {
      return toast(`SketchUp doesn't know "${name}" yet - restart SketchUp after installing the new version.`, true, 9000);
    }
    window.sketchup[name](...args);
  }

  const debounce = (fn, ms) => { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; };
  const mat = () => S.materials.find((m) => m.name === S.material);
  const tileMax = () => { const m = mat(); return m ? Math.max(m.tile[0], m.tile[1]) : 0; };
  const payload = () => JSON.stringify({ material: S.material, settings: S.settings });

  const requestPreview = debounce(() => { if (S.material) call("preview", payload()); }, 150);
  const save = debounce(() => call("save", JSON.stringify(S.settings)), 800);
  function changed() { requestPreview(); save(); }

  // ------------------------------------------------------------------ form

  function fillMaterials() {
    const sel = $("material");
    sel.innerHTML = "";
    if (!S.materials.length) {
      sel.appendChild(new Option("(no textured materials in this model)", ""));
    }
    S.materials.forEach((m) => sel.appendChild(new Option(m.label, m.name)));
    if (S.material && !mat()) S.material = null;
    if (!S.material && S.materials.length) S.material = S.materials[0].name;
    sel.value = S.material || "";
    showMaterial();
  }

  function showMaterial() {
    const m = mat();
    $("tileInfo").textContent = m ? `Texture repeats every ${m.size}` : "Paint something with a textured material, or pick one in the Materials panel.";
    $("seamWarn").textContent = "";
    if (m && !S.images[m.name]) call("texture", m.name);
    else if (m) showSeam(S.images[m.name]);
    updateButtons();
  }

  function showSeam(entry) {
    const s = entry && entry.seam;
    if (!s) return;
    const sides = [s.lr > 3 && "left/right", s.tb > 3 && "top/bottom"].filter(Boolean);
    $("seamWarn").textContent = sides.length
      ? `This texture may not be seamless (its ${sides.join(" and ")} edges don't match). Random patches hide that; Mirror only will show lines.`
      : "";
  }

  function showSettings() {
    const s = S.settings;
    document.querySelectorAll("input[name=mode]").forEach((r) => (r.checked = r.value === s.mode));
    $("offset").value = s.offset; $("offsetV").textContent = `${Math.round(s.offset)}%`;
    $("rotation").value = s.rotation; $("rotationV").textContent = `±${Math.round(s.rotation)}°`;
    $("scale").value = s.scale; $("scaleV").textContent = `±${Math.round(s.scale)}%`;
    $("seed").value = s.seed;
    const t = tileMax();
    $("patchTiles").textContent = s.patch_size
      ? (t ? `= ${(s.patch_size / t).toFixed(2).replace(/\.?0+$/, "")} × texture` : "")
      : `= ${(+s.patch_tiles).toFixed(1)} × texture (auto)`;
    $("randomOnly").classList.toggle("dim", s.mode === "mirror");
    $("modeNote").textContent = s.mode === "mirror"
      ? "Flips whole rows and columns of tiles. No seams on a seamless texture, but less variety."
      : "Each patch gets its own offset, rotation and scale. Breaks repetition best; small seams between patches.";
    // Mirror with patches smaller than the texture makes obvious mirror-image
    // shapes (Chris's test, 2' patches on a 5' texture).
    const ratio = t ? (s.patch_size ? s.patch_size / t : +s.patch_tiles) : 1;
    $("mirrorWarn").textContent = s.mode === "mirror" && ratio < 0.99
      ? "Patch size is smaller than the texture: Mirror only will show mirror-image shapes. Use Random patches, or a patch size of at least 1 × texture."
      : "";
  }

  function showSelection() {
    const s = S.selection, el = $("sel");
    const edit = s.groups > 0;
    el.className = edit ? "edit" : "";
    const parts = [];
    if (s.faces) parts.push(`${s.faces} face${s.faces === 1 ? "" : "s"}`);
    if (s.instances) parts.push(`${s.instances} group${s.instances === 1 ? "" : "s"}/component${s.instances === 1 ? "" : "s"}`);
    if (edit) {
      el.textContent = `Editing ${s.groups} patch group${s.groups === 1 ? "" : "s"}` +
        (s.group ? ` (seed ${s.group.settings.seed}, ${s.group.patches} patches)` : "");
    } else {
      el.textContent = parts.length ? `Selected: ${parts.join(", ")}` : "Nothing selected - the preview shows a sample square.";
    }
    // Load a newly selected patch group's settings into the form.
    const key = edit && s.group ? JSON.stringify(s.group) : null;
    if (key && key !== S.groupKey) {
      S.settings = Object.assign({}, S.settings, s.group.settings);
      if (S.materials.some((m) => m.name === s.group.source)) { S.material = s.group.source; $("material").value = S.material; showMaterial(); }
      showSettings();
    }
    S.groupKey = key;
    updateButtons();
  }

  function updateButtons() {
    const s = S.selection, edit = s.groups > 0;
    $("bApply").hidden = edit;
    $("bReroll").hidden = $("bUpdate").hidden = $("bRemove").hidden = !edit;
    $("bRemove").disabled = S.busy;
    $("bApply").disabled = S.busy || !S.material || !(s.faces || s.instances);
    $("bUpdate").disabled = $("bReroll").disabled = S.busy || !S.material;
  }

  function showPreview() {
    const d = S.preview, img = S.images[S.material] && S.images[S.material].img;
    AntiTilePreview.draw($("cv"), d, img, { before: S.before, edges: S.edges });
    if (!d) return;
    $("pvTag").textContent = { sample: "Sample square", group: "Selected patch group", faces: "Largest selected face" }[d.source] || "";
    const n = d.count > 1 ? ` (${d.count} faces, ≈ ${d.total} patches in all)` : "";
    $("estimate").textContent = d.patches ? `≈ ${d.estimate} patches${n}` : `≈ ${d.estimate} patches - too many to preview${n}`;
    $("countWarn").textContent = d.warn ? `That's a lot of patches: SketchUp may slow down. Try a bigger patch size.` : "";
    if (document.activeElement !== $("patchSize")) $("patchSize").value = d.patch_text;
  }

  function busy(on) { S.busy = on; updateButtons(); }

  // Debounced: dragging a colour slider in the Materials panel sends many updates.
  const refreshMaterials = debounce(() => {
    const d = S.pendingMaterials;
    S.materials = d.materials || [];
    // Follow the native Materials panel unless a patch group is being edited.
    if (d.current && !S.selection.groups) S.material = d.current;
    delete S.images[S.material]; // texture or its size may have changed
    fillMaterials();
    showSettings();
    requestPreview();
    if (window.BakeTab) BakeTab.materials(d.materials, d.current);
  }, 300);

  // ------------------------------------------------------------------ Ruby -> JS

  const App = {
    init(state) {
      $("ver").textContent = "v" + VERSION;
      if (state.version !== VERSION) {
        toast(`Panel is v${VERSION} but SketchUp loaded v${state.version}. Restart SketchUp to finish updating.`, true, 12000);
      }
      S.defaults = state.defaults;
      S.settings = Object.assign({}, state.defaults, state.settings);
      S.materials = state.materials || [];
      S.material = state.current;
      fillMaterials();
      showSettings();
      S.selection = state.selection || S.selection;
      showSelection();
      App.showing(state.showing || "patches");
      if (window.BakeTab) BakeTab.init(state, { call, toast, $ });
      App.tab(state.tab || "patch");
      requestPreview();
    },
    // Which the model shows: patches (SketchUp exports) or the original faces.
    showing(d) {
      S.showing = typeof d === "string" ? d : d.showing;
      $("sPatches").classList.toggle("on", S.showing !== "originals");
      $("sOriginals").classList.toggle("on", S.showing === "originals");
      $("showNote").textContent = S.showing === "originals"
        ? "Original faces showing: use this for Twinmotion / Enscape. Patches are hidden, not lost."
        : "Patches showing: use this for SketchUp exports.";
      if (d && d.recreated) toast(`Rebuilt ${d.recreated} original face${d.recreated === 1 ? "" : "s"} for patch groups made before 0.1.3.`, false, 7000);
    },
    tab(name) {
      const bake = name === "bake";
      $("tPatch").classList.toggle("on", !bake); $("tBake").classList.toggle("on", bake);
      $("pPatch").classList.toggle("on", !bake); $("pBake").classList.toggle("on", bake);
      if (!bake) showPreview();
      else if (window.BakeTab) BakeTab.show();
    },
    selection(s) { S.selection = s; S.busy = false; showSelection(); requestPreview(); },
    // Pushed by Ruby whenever a material is picked, added or edited in the
    // Materials panel (its texture or size may have changed).
    materials(d) { S.pendingMaterials = d; refreshMaterials(); },
    texture(d) {
      if (!d.url) return;
      const img = new Image();
      img.onload = () => {
        let seam = null;
        try { seam = AntiTilePreview.seamScore(img); } catch (e) { /* ignore */ }
        S.images[d.name] = { img, seam };
        if (d.name === S.material) { showSeam(S.images[d.name]); showPreview(); }
      };
      img.src = d.url;
    },
    preview(d) {
      if (d.error) { S.preview = null; $("estimate").textContent = d.error; showPreview(); return; }
      S.preview = d; showPreview();
    },
    length(d) {
      if (d.error) { toast(d.error, true); showPreview(); return; }
      if (d.inches > 0) { S.settings.patch_size = d.inches; showSettings(); changed(); }
    },
    done(r) {
      busy(false);
      if (r.action === "remove") { toast(`Removed ${r.removed} patch group${r.removed === 1 ? "" : "s"}; original face${r.removed === 1 ? "" : "s"} restored.`); return; }
      if (r.action === "apply") { App.showing("patches"); }
      if (r.action === "apply") toast(`Made ${r.patches} patches on ${r.faces} face${r.faces === 1 ? "" : "s"}.`);
      else toast(`${r.action === "rerandomize" ? "Re-randomized" : "Updated"} ${r.groups} group${r.groups === 1 ? "" : "s"} (seed ${r.seed}, ${r.patches} patches).`);
      if (r.check === false) toast("SketchUp placed the texture differently than expected. Please send a screenshot (see TESTING.md).", true, 12000);
    },
    error(msg) { busy(false); toast(msg, true, 9000); if (window.BakeTab) BakeTab.failed(); },
    // Bake tab (bake_tab.js)
    bakeSource(d) { BakeTab.source(d); },
    bakeSelection(d) { BakeTab.selection(d); },
    bakeAck(i) { BakeTab.ack(i); },
    bakeDone(r) { BakeTab.done(r); App.showing("patches"); },
  };
  // Report any JS error to the Ruby Console instead of failing silently.
  Object.keys(App).forEach((k) => {
    const f = App[k];
    App[k] = function (...a) {
      try { return f.apply(this, a); } catch (e) { toast(`Panel error: ${e.message}`, true, 8000); if (SU && window.sketchup.log) window.sketchup.log(`${k}: ${e.stack || e}`); }
    };
  });
  window.App = App;

  // ------------------------------------------------------------------ events

  $("tPatch").addEventListener("click", () => App.tab("patch"));
  $("tBake").addEventListener("click", () => App.tab("bake"));
  $("material").addEventListener("change", (e) => { S.material = e.target.value; showMaterial(); requestPreview(); });
  document.querySelectorAll("input[name=mode]").forEach((r) =>
    r.addEventListener("change", () => { S.settings.mode = r.value; showSettings(); changed(); }));
  ["offset", "rotation", "scale"].forEach((id) =>
    $(id).addEventListener("input", (e) => { S.settings[id] = +e.target.value; showSettings(); changed(); }));
  $("seed").addEventListener("change", (e) => { S.settings.seed = Math.abs(parseInt(e.target.value, 10) || 0); showSettings(); changed(); });
  $("bDice").addEventListener("click", () => { S.settings.seed = 1 + Math.floor(Math.random() * 999999); showSettings(); changed(); });
  $("patchSize").addEventListener("change", (e) => call("length", e.target.value));
  $("patchSize").addEventListener("keydown", (e) => { if (e.key === "Enter") e.target.blur(); });
  $("vAfter").addEventListener("click", () => { S.before = false; $("vAfter").classList.add("on"); $("vBefore").classList.remove("on"); showPreview(); });
  $("vBefore").addEventListener("click", () => { S.before = true; $("vBefore").classList.add("on"); $("vAfter").classList.remove("on"); showPreview(); });
  $("showEdges").addEventListener("change", (e) => { S.edges = e.target.checked; showPreview(); });
  $("bReset").addEventListener("click", () => { S.settings = Object.assign({}, S.defaults); showSettings(); changed(); toast("Settings reset to defaults"); });
  $("bApply").addEventListener("click", () => { busy(true); call("apply", payload()); });
  $("bUpdate").addEventListener("click", () => { busy(true); call("update", payload()); });
  $("bReroll").addEventListener("click", () => { busy(true); call("rerandomize"); });
  $("bRemove").addEventListener("click", () => { busy(true); call("remove"); });
  $("sPatches").addEventListener("click", () => call("toggle", "patches"));
  $("sOriginals").addEventListener("click", () => call("toggle", "originals"));
  window.addEventListener("resize", debounce(showPreview, 100));

  if (SU) call("ready");
  else App.init({ version: VERSION, materials: [], selection: { faces: 0, instances: 0, groups: 0 },
                  settings: {}, defaults: { mode: "random", patch_size: null, patch_tiles: 1, offset: 100, rotation: 180, scale: 8, seed: 1 } });
})();
