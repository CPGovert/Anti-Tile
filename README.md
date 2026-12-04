# Anti-Tile

A SketchUp extension that hides visible texture repetition on big ground
surfaces (gravel, dirt, grass, asphalt, large concrete slabs), similar to
Twinmotion's texture randomization. It's made for organic, noise-like textures;
it isn't meant for bricks, pavers, tiles or wood planks.

| Plain repeat | Random patches | Mirror only |
|---|---|---|
| ![](docs/preview_plain.png) | ![](docs/preview_random.png) | ![](docs/preview_mirror.png) |

**Status: Phase 2.** Patch Randomizer and *Bake Non-Repeating Material* work.
Phase 3 (PBR maps, re-bake, polish) is next.

## Install

1. Download `releases/cg_anti_tile-<version>.rbz`.
2. SketchUp: **Extensions > Extension Manager > Install Extension**, pick the .rbz.
3. **Restart SketchUp.** (SketchUp keeps the old version loaded until you do;
   the panel warns you if you forget.)

Needs SketchUp 2022 or newer (Windows or Mac).

## Use: Patch Randomizer

1. Paint the ground with a textured material (or pick one in the Materials panel).
2. Select the ground face(s). You can also select a group or component: then
   every face inside it painted with that material is used.
3. Click **Patch Randomize** (toolbar, Extensions > Anti-Tile, or right-click).
4. Adjust the settings while watching the preview (*Anti-Tile* vs *Plain repeat*),
   then click **Randomize patches**.

Each face gets a group named *Anti-Tile patches* on top of it. Inside it, the
face is split into irregular patches, and each patch gets its own texture
offset, rotation and slight scale change. The split lines are softened so they
don't show. **One Ctrl+Z undoes the whole thing.**

The original face is **kept, untouched**: it moves to the tag
*Anti-Tile: Original*, which is hidden. The patches are on *Anti-Tile: Patches*.

### Originals or patches (toggle)

**Toggle Originals / Patches** (toolbar, Extensions > Anti-Tile, right-click,
or *Model shows* at the top of the panel) switches every patch group in the
model at once:

| Show | Use for |
|---|---|
| **Patches** | SketchUp's own exports (zoomed-out views where the repeat shows) |
| **Original faces** | Twinmotion with a material that has a grid or pattern (brick, pavers, tile): on patches it comes out in rotated pieces |

Tested in Twinmotion (0.1.3): with **Patches** showing, Twinmotion materials
swapped onto them follow the patch positions too. For organic materials (gravel,
grass) that **removes the repeat in Twinmotion as well**. For grid materials it
breaks the pattern up, so show Original faces for those.

Nothing is deleted either way. It's ordinary tag visibility, so you can also do
it in the Tags panel, and **scenes remember it**: if you use scenes, update the
scene after toggling (or the scene switches it back when you click its tab).

To get rid of the patches for good, select the group and use **Remove Patches
(restore original)**: the group is deleted and the face goes back to its own tag.

Patch groups made with 0.1.2 or older replaced their face. The first toggle
rebuilds a plain face for each of them (same outline and material, default
texture position).

To change it later, click the group once, then **Re-randomize / Edit**: change
settings and **Apply to group**, or **Re-randomize** for a fresh seed. The
right-click menu also has *Re-randomize*. Settings are stored on the group,
so this works after saving and reopening the model.

### Settings

| Setting | What it does |
|---|---|
| Material | Source material. Follows the Materials panel selection; the list shows every textured material in the model. |
| Mode | **Random patches**: offset, rotation and scale per patch. Breaks up repetition best, but there are faint seams between patches. **Mirror only**: flips whole rows and columns of tiles. No seams on a seamless texture, but less variety. |
| Patch size | In model units; what you type is kept even if you later change the texture's size. Default (auto) is the texture's own size. **Keep it at or below the texture size**: a patch bigger than the texture still shows the repeat inside itself. |
| Offset | How far each patch's texture slides, as % of one tile (100% = anywhere). |
| Rotation | ± degrees. 180 = any direction. |
| Scale | ± % size change per patch (up to 15%). |
| Seed | Same seed, same result. 🎲 picks a new one. |

### Recommended settings

The rule that matters most (found in testing): **patch size between ½ and 1 × the
texture size.** Each patch then shows one random piece of the texture with no
repeat inside it. Keep the texture at its true real-world size rather than
stretching it to get bigger patches - stretching blurs it up close.

| Surface | Mode | Patch size | Offset | Rotation | Scale |
|---|---|---|---|---|---|
| Gravel / dirt | Random | ½-1 × texture | 100% | ±180° | ±8% |
| Grass (no mowing stripes) | Random | ½-1 × texture | 100% | ±180° | ±10% |
| Asphalt | Random | 1 × texture | 100% | ±180° (±15° if it has streaks) | ±5% |
| Concrete, broom finish or directional | Mirror only, or Random with ±5° | 1 × texture | 100% | ±0-5° | ±3% |
| Concrete, mottled / polished slab | Random | 1 × texture | 100% | ±180° | ±5% |

Small textures on big areas mean a lot of patches (it warns above about 2,000).
That's what *Bake Non-Repeating Material* (next phase) is for: it makes one big
texture with no repeat, so patches can be large again.

If the panel says the texture **may not be seamless**, use Random (it hides the
texture's own seams); Mirror only would show them as lines.

### Good to know

- **Repainting a patch with the Paint Bucket resets that patch's random
  position.** To change the material, use Edit and pick the new material there.
- The patch group stays on the face's own tag, so hiding that tag (say *Site*)
  still hides the patches.
- For groups or components that
  have copies elsewhere, Anti-Tile asks first and then makes the selected ones
  unique, so the copies aren't changed.
- It warns before making more than about 2,000 patches. Use a bigger patch size
  for very large areas.
- The patches are ordinary faces with ordinary texture positions, imported by
  Twinmotion as a group named *Anti-Tile_patches*. A material swapped onto them
  in Twinmotion follows each patch's random position (good for gravel and grass,
  bad for brick or pavers).

## Use: Bake Non-Repeating Material

For big areas, especially zoomed-out SketchUp exports. It makes a new material
whose texture covers a large area with no visible repeat, then puts it on the
selected faces as patches, so the bake's own repeat doesn't show either.

1. Select the ground (faces, a group, or existing patch groups).
2. Click **Bake** (toolbar, Extensions > Anti-Tile, right-click, or the panel's
   **Bake Material** tab).
3. Pick the material and a **Surface**. No sizes to work out: the summary line
   says how much ground the bake covers, how sharp it is and how many patches
   it makes, for example *Bake covers 40' × 40' · as sharp as the original ·
   about 25 patches · ≈ 20 MB*.
4. Check the preview (*Anti-Tile*, *Plain repeat*, and the small *Source | Bake* close-up under it, at 1:1 pixels), then click
   **Bake and apply** (20-40 seconds for 8K). One Ctrl+Z undoes it.

The new material is called e.g. *Gravel (Anti-Tile)*. Your original material
and faces aren't changed, so **Model shows: Original faces** still gives
Twinmotion the clean originals. With nothing selected, Bake only makes the
material. Selecting existing patch groups swaps their material for the bake.

| Setting | What it does |
|---|---|
| Surface | Starting point: how big the blended pieces are, how soft the blend is, whether pieces turn. |
| Detail | **Sharp** (default): the bake is as sharp as your original. **Balanced**: covers twice the ground, half the patches, a bit softer up close. |
| 2K / 4K / 8K | Image size. 8K is best; 4K if SketchUp gets slow. |
| More settings | Piece size, blend, rotate, seed, light/dark variation and grunge (both off by default). |

How the size is chosen: the bake holds as many copies of your texture as fit at
its original sharpness. An 8K bake of a 1K texture holds 8 × 8 copies (40' for a
5' texture); of a 2K texture, 4 × 4; of a 512 px texture, 16 × 16.

| Surface | Rotate | Blend | Piece size |
|---|---|---|---|
| Gravel | yes | crisp (25%) | 0.8 |
| Dirt | yes | 35% | 0.7 |
| Grass | yes | soft (45%) | 0.6 |
| Asphalt | yes | 30% | 0.8 |
| Concrete, broom finish | **no** | 30% | 0.9 |
| Concrete slab | yes | 35% | 0.8 |

Keep **Window > Preferences > Graphics > Use maximum texture size** on;
otherwise SketchUp shows big textures blurry.

There's also a standalone test page, `releases/bake_test.html`, that runs in any
browser (no SketchUp) for trying textures and settings.

## For development

| | |
|---|---|
| Test everything | `tests/run_all.sh` |
| Build | `python3 tools/build.py --check` (add `--release` to keep a copy in `releases/`) |
| Icons | `python3 tools/render_icons.py` |

The pure logic (layouts, UV math, random numbers) lives in
`src/cg_anti_tile/logic/` and is tested with plain Ruby. See `CLAUDE.md` and
`TESTING.md`.
