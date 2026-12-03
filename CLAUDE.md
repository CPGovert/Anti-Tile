# SketchUp extension — notes for Claude

This repo started from **sketchup-extension-template**, Chris Govert's
starting point for SketchUp (.rbz) extensions. Sister projects with full
history: `sketchup-4d-schedule`, `sketchup-path-array`, `sketchup-sort-rename`
(all under github.com/CPGovert). When something here is unclear, those repos
show the patterns at full size.

If `src/cg_my_tool.rb` still exists, the template hasn't been renamed yet:
run `python3 tools/new_extension.py "Tool Name"` first.

## Who it's for

Chris Govert — marketing at Hoffman (construction). Windows, **SketchUp 2026**,
renders in **Enscape** and **Twinmotion**, edits video in **Premiere**. A strong
SketchUp user, not a programmer: explain plainly, give him a finished .rbz,
tell him exactly what to check. He tests in SketchUp and reports back with
screenshots; nothing can be run in SketchUp from Claude's side.

Preferences seen across projects: Trimble-style toolbar icons; fractions
(1/16") rather than decimals; live previews; dark themes for presentation
output; landscape video; legible from across a room on a TV; never silently
change data he imported (warn heavily first); numbering 0001, 0002…

## Layout

```
src/cg_my_tool.rb           loader: registers the extension; ext.version   <- version 1
src/cg_my_tool/main.rb      the extension; VERSION constant                 <- version 2
src/cg_my_tool/ui/          HtmlDialog panel: index.html + app.js (VERSION) <- version 3
src/cg_my_tool/icons/       SVG icons + 24px PNG (tools/render_icons.py)
tools/build.py              src/ -> dist/<id>-<version>.rbz  (--check, --release)
tools/new_extension.py      one-time rename of the template
tools/render_icons.py       SVG -> PNG + docs/icons.png preview sheet
tests/run_all.sh            syntax + build, Ruby tests, panel test
tests/sketchup_stub.rb      SketchUp API stand-in (grow it as needed)
tests/main_test.rb          Ruby logic tests
tests/ui_test.py            real panel in headless Chromium with a fake `sketchup`
releases/                   every .rbz handed to Chris (create with --release)
docs/HISTORY.md             what was asked, in his words, and what shipped
```

A .rbz is a zip with the loader `.rb` and the folder of the same name at its
root. Extension Manager → Install Extension installs it.

## Release checklist

1. Bump the version in **three places** (loader, main.rb `VERSION`, app.js
   `VERSION`). `tests/main_test.rb` fails if they differ.
2. `tests/run_all.sh`, then `python3 tools/build.py --check --release`.
3. Add a line to `docs/HISTORY.md` (what changed, why, his words).
4. Commit `releases/<id>-<version>.rbz` with the source.
5. Tell Chris: install, then **restart SketchUp** — SketchUp keeps the old Ruby
   loaded until restart. (The panel's version handshake shows a warning if he
   forgets; a missing callback shows "restart SketchUp" too.)
6. List what he should check in SketchUp; be honest about what the tests can't
   prove.

## Lessons learned (each one was a real bug or request)

- **Measure geometry, not origins.** `transformation.origin` can be anywhere;
  use the definition bounds' 8 corners transformed into place.
- **Respect the open group's axes.** Positions come back in model axes even
  inside an open group; convert with `model.edit_transform.inverse`.
- **One undo step per action:** `start_operation(name, true)` …
  `commit_operation`; `abort_operation` on error or Cancel. Live previews run
  inside one operation so Cancel restores everything.
- **Redraw after changing the model from a dialog** (`view.invalidate`) —
  otherwise nothing updates until the user orbits.
- **Store data on entities** with attribute dictionaries (saved in the .skp),
  JSON for anything structured. Name the dictionary after the extension.
- **File pickers:** `UI.openpanel` filters with odd syntax hide files; use
  plain descriptions plus an "All files" option, and accept drag-and-drop.
- **HtmlDialog:** JS → Ruby is `sketchup.name(args)`; Ruby → JS is
  `execute_script("App.fn(json)")`. Wrap callbacks so errors reach the Ruby
  Console and the panel. Make Ruby ack long-running steps (JS waits for the
  ack before sending the next) instead of firing a backlog — that's what made
  4D playback pause instantly.
- **Big data from JS to Ruby:** send ~2 MB base64 chunks, Ruby appends and
  acks each one.
- SketchUp 2026's dialog browser is Chromium ~137 on a `file://` page (secure
  context: WebCodecs, canvas, etc. work; no network). Claimed codec support
  can still fail on real hardware — always have a fallback.
- Windows-only features (docking via Fiddle/user32) must be guarded with
  `Sketchup.platform == :platform_win`.
- Icons: SVG on Windows, PNG on Mac (`icon(name)` helper picks).
- Numbers shown to Chris use feet-inches with fractions; metric models use
  SketchUp's own formatting.

## Testing approach

Real SketchUp isn't available, so: Ruby logic runs against
`tests/sketchup_stub.rb`; the panel runs in headless Chromium (Playwright) with
a fake `window.sketchup` that answers like Ruby. Screenshot dialogs and look at
them. For anything only SketchUp can prove (rendering, selection behaviour,
performance on big models), say so and ask Chris to check.
