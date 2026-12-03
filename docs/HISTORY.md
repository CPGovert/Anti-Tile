# History

What Chris asked for (in his words where it matters) and what shipped, newest
last. Add a row every release.

| Version | Date | Change | Asked as |
|---|---|---|---|
| 0.1.0 | 2026-12-03 | Phase 1: renamed template to Anti-Tile. Patch Randomizer: Voronoi patches (or mirror-only row/column flips) with random offset/rotation/scale per patch, holes and groups/components handled, one undo step, settings stored on the group for Re-randomize / Edit. Panel with live texture preview, seamless check, remembered settings. Bake tab is a placeholder. | "hides visible texture repetition on large surfaces like dirt, gravel, grass, asphalt and big concrete slabs, similar to Twinmotion's texture randomization" |
| 0.1.1 | 2026-12-03 | Fix: patches are now built directly as exact faces instead of drawing split lines for SketchUp to cut. In SketchUp the cut stopped partway (336 of ~1,179 patches, a third of the face untouched) and the split lines stayed visible. Patches now always cover the whole face, inside edges are shared and hidden, and the count matches the preview. Preview draws the exact patch shapes. | First test: "Is this what you were asking for or did I do something wrong here?" (screenshot) |
| 0.1.2 | 2026-12-03 | Default patch size is now 1 × texture (was 3 ×); README recommends ½-1 ×. Patch size is stored as the typed length, so changing the texture's size in the Materials panel no longer silently changes it (the panel showed 6' but would have built 36' patches). Panel refreshes when a material is edited. | "It works better when the size of the texture = the patch size. Potentially even better when the patch size is half the material size" |
