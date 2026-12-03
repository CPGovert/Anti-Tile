/* My Tool panel. Talks to Ruby through window.sketchup (HtmlDialog callbacks);
   Ruby answers by calling App.<fn>(data). */
(function () {
  "use strict";
  const VERSION = "0.1.0"; // keep in step with main.rb VERSION and the loader's ext.version
  const $ = (id) => document.getElementById(id);
  const SU = typeof window.sketchup !== "undefined";

  let toastTimer = null;
  function toast(msg, warn, ms) {
    const t = $("toast");
    t.textContent = msg;
    t.className = warn ? "warn" : "";
    t.style.display = "block";
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => (t.style.display = "none"), ms || 3200);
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

  function showSelection(n) {
    $("sel").textContent = n ? `${n} object${n === 1 ? "" : "s"} selected` : "Nothing selected";
    $("bNumber").disabled = n < 2;
  }

  const App = {
    init(state) {
      $("ver").textContent = "v" + VERSION;
      if (state.version !== VERSION) {
        toast(`Panel is v${VERSION} but SketchUp loaded v${state.version}. Restart SketchUp to finish updating.`, true, 12000);
      }
      showSelection(state.selected);
    },
    selection(n) { showSelection(n); },
    done(r) { if (r && r.count) toast(`Numbered ${r.count} objects`); },
    error(msg) { toast(msg, true, 8000); },
  };
  // Report any JS error to the Ruby Console instead of failing silently.
  Object.keys(App).forEach((k) => {
    const f = App[k];
    App[k] = function (...a) {
      try { return f.apply(this, a); } catch (e) { toast(`Panel error: ${e.message}`, true, 8000); if (SU && window.sketchup.log) window.sketchup.log(`${k}: ${e.stack || e}`); }
    };
  });
  window.App = App;

  $("bNumber").addEventListener("click", () => call("number"));
  if (SU) call("ready");
  else App.init({ version: VERSION, selected: 0 }); // opened in a normal browser
})();
