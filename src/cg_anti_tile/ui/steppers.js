/* Anti-Tile panel - every slider gets − / + buttons (one step per click,
   hold to repeat) and a value you can click to type a number (Chris, 0.2.1).
   Both just move the slider and fire its normal "input"/"change" events, so
   the existing code that reads the sliders needs no changes. Typed numbers
   are kept within the slider's range. */
(function () {
  "use strict";
  function fire(r) { r.dispatchEvent(new Event("input", { bubbles: true })); r.dispatchEvent(new Event("change", { bubbles: true })); }
  function setTo(r, v) {
    const min = +r.min, max = +r.max, step = +r.step || 1;
    v = Math.min(max, Math.max(min, Math.round((v - min) / step) * step + min));
    v = +v.toFixed(6);
    if (+r.value === v) return false;
    r.value = v; fire(r); return true;
  }
  function button(text, title, dir, r) {
    const b = document.createElement("button");
    b.type = "button"; b.className = "step"; b.textContent = text; b.title = title; b.tabIndex = -1;
    let t1 = 0, t2 = 0;
    const once = () => setTo(r, +r.value + dir * (+r.step || 1));
    const stop = () => { clearTimeout(t1); clearInterval(t2); };
    b.addEventListener("pointerdown", (e) => { e.preventDefault(); once(); t1 = setTimeout(() => { t2 = setInterval(() => { if (!once()) stop(); }, 70); }, 400); });
    ["pointerup", "pointerleave", "pointercancel"].forEach((ev) => b.addEventListener(ev, stop));
    b.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); once(); } });
    return b;
  }
  // Click the value to type; Enter or clicking away sets it, Esc cancels.
  // "30" on a 0..1 slider shown as a percentage means 30%.
  function editable(span, r) {
    span.title = "Click to type a value";
    span.classList.add("edit");
    span.addEventListener("click", () => {
      if (span.hidden) return;
      const inp = document.createElement("input");
      inp.type = "text"; inp.className = "valedit";
      inp.value = (span.textContent.match(/-?\d+(\.\d+)?/) || [r.value])[0];
      span.hidden = true; span.after(inp); inp.focus(); inp.select();
      let done = false;
      const finish = (keep) => {
        if (done) return; done = true;
        if (keep) {
          let v = parseFloat(inp.value.replace(",", "."));
          if (isFinite(v)) {
            if (+r.max <= 1 && Math.abs(v) > 1) v /= 100;
            setTo(r, v);
          }
        }
        inp.remove(); span.hidden = false;
      };
      inp.addEventListener("keydown", (e) => { if (e.key === "Enter") finish(true); else if (e.key === "Escape") finish(false); });
      inp.addEventListener("blur", () => finish(true));
    });
  }
  document.querySelectorAll('.row input[type="range"]').forEach((r) => {
    r.before(button("−", "Smaller (hold to repeat)", -1, r));
    r.after(button("+", "Bigger (hold to repeat)", 1, r));
    const span = document.getElementById(r.id + "V");
    if (span) editable(span, r);
  });
  window.AntiTileSteppers = { setTo };
})();
