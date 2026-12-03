# SketchUp extension template

Starting point for a new SketchUp (.rbz) extension, with everything learned
building 4D Schedule, Path Array and Sort & Rename already in place:

- loader + main.rb with a toolbar button, Extensions menu and right-click item
- an HtmlDialog panel wired both ways, with a version handshake that warns
  when SketchUp needs a restart after an update
- one-undo-step operations, attribute storage, geometry measured in the open
  group's axes
- `tools/build.py` to make the .rbz, `tools/render_icons.py` for icons
- tests that run without SketchUp (Ruby API stand-in + headless browser panel)
- `CLAUDE.md` so a new Claude Code session knows the conventions and
  Chris's preferences from the start

![Example panel](docs/panel.png)

## Start a new extension

1. On GitHub: **Use this template → Create a new repository** (e.g.
   `sketchup-fence-builder`, Private).
2. Open a Claude Code session on the new repo and say what the tool should do.
   The first step it takes is `python3 tools/new_extension.py "Fence Builder"`,
   which renames everything (`cg_my_tool` → `cg_fence_builder`, `MyTool` →
   `FenceBuilder`, "My Tool" → "Fence Builder").
3. Build with `python3 tools/build.py --check --release`, install the .rbz from
   `releases/`, **restart SketchUp**.

## Commands

| | |
|---|---|
| Build | `python3 tools/build.py --check` (add `--release` to keep a copy in `releases/`) |
| Test | `tests/run_all.sh` |
| Icons | `python3 tools/render_icons.py` |
