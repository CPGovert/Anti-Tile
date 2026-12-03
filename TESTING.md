# Testing Anti-Tile in SketchUp

The automated tests (`tests/run_all.sh`) cover the patch layouts, UV math,
seeds and the panel, but they can't run SketchUp itself. This checklist covers
the rest. For each item, note **pass / fail** and send a screenshot of anything
odd. If something fails, also send what the Ruby Console printed
(**Extensions > Developer > Ruby Console**, or **Window > Ruby Console**).

Test model: a 40' × 30' rectangle on the ground, painted with a seamless gravel
texture whose size is about 1 m (3' 3 3/8").

## Phase 1: Patch Randomizer

### 0. Install
- [ ] Extension Manager > Install Extension > `cg_anti_tile-0.1.3.rbz`, then **restart SketchUp**.
- [ ] An **Anti-Tile** toolbar shows four buttons: Patch Randomize, Bake, Re-randomize / Edit, Toggle Originals / Patches. Icons look right on your screen.
- [ ] **Extensions > Anti-Tile** has the same four items plus *Re-randomize Selected Patch Groups*, *Show Patches*, *Show Original Faces* and *Remove Selected Patch Groups*.

### 1. Texture placement: check this first
This is the one part where I couldn't confirm SketchUp's exact behaviour from
the docs.
- [ ] Select the rectangle, open Patch Randomize, set **Offset 0, Rotation 0, Scale 0**, then Randomize. The result should look **exactly like plain tiling**, with no visible seams and the same texture size as before. *(If the texture is now huge or tiny, UV units work differently from what I assumed.)*
- [ ] Undo. Choose **Mirror only**, Randomize. Some rows and columns should be visibly mirrored. With patch edges hidden you should see no seams, only "fold" symmetry.
- [ ] If a red message says *"SketchUp placed the texture differently than expected"*, send a screenshot plus the Ruby Console text.

### 2. Simple face
- [ ] Default settings. The panel's preview should look like the result in the model, and the
      patch count in the message at the bottom of the panel ("Made … patches") should match the panel's "≈ … patches".
- [ ] Patches cover the **whole** face, edge to edge (v0.1.0 stopped partway).
- [ ] The patch edges are hidden in the viewport, with the group selected and not selected; the outline stays visible.
- [ ] Turn on **View > Hidden Geometry**: the patch lines appear as soft dashed lines.
- [ ] The result is one group named *Anti-Tile patches*, on the same tag as the original face.
- [ ] The Tags panel now has *Anti-Tile: Original* (hidden) and *Anti-Tile: Patches* (visible). The original face is still there on the hidden tag.
- [ ] **Ctrl+Z once** removes the patches and puts the original face back on its own tag, exactly as it was.
- [ ] Same seed twice (undo, randomize again) gives an identical pattern.

### 3. Face with holes
- [ ] Draw a rectangle and a circle inside it, then delete the circle's face to make a hole. Randomize: no patches appear inside the hole, and the hole's edge is clean.
- [ ] Also try an L-shaped face.

### 4. Faces inside groups and components
- [ ] Put the ground in a **group**, select the group (closed) and Randomize. Only faces painted with the gravel material change; others in the group (a wall, say) stay as they were.
- [ ] Open the group (double-click), select the face inside and Randomize. The result lands in the right place, not offset or rotated. Repeat with the group **moved and rotated** first.
- [ ] Make a **component** with 2 copies, select one and Randomize. You're asked about making it unique; answering **No** changes nothing. Answering **Yes** changes only the selected copy.

### 5. Re-randomize / Edit
- [ ] Click a patch group, then **Re-randomize / Edit**. The panel shows *Editing 1 patch group (seed …)* with its settings loaded.
- [ ] **Re-randomize**: new pattern, new seed shown. **Ctrl+Z once** restores the previous pattern.
- [ ] Change Rotation, then **Apply to group**: the result updates.
- [ ] Right-click the group > *Anti-Tile: Re-randomize* works without the panel open.
- [ ] Save, close and reopen the model; Re-randomize still works.

### 6. Toggle Originals / Patches (new in 0.1.3)
- [ ] Click **Toggle**: the patches disappear and the plain original face shows, in exactly the same place. Click again: patches back. The panel's *Model shows* follows along (and switches it too).
- [ ] No flicker or z-fighting either way (only one of the two is ever visible).
- [ ] Hide the face's own tag (e.g. *Site*) with patches showing: the patches hide too.
- [ ] **Scenes:** make a scene, toggle, click the scene tab. It switches back to how the scene was saved; *Update Scene* keeps the new state. Tell me if this is annoying; I can make the toggle update scenes.
- [ ] **Twinmotion import, with Original faces showing:** the ground comes in once (not twice), with its normal material, and Twinmotion's material swap / grunge behaves as it did before Anti-Tile. **This is the one I can't check from here**: Twinmotion may import hidden tags too, and two faces in the same place would flicker. If it does, tell me which way you import (Datasmith exporter, direct .skp or LiveSync).
- [ ] Same for Enscape (it only renders what's visible, so it should be fine).
- [ ] Select a patch group > right-click > *Remove Patches (restore original)*: the group goes, the face is back on its own tag, and one Ctrl+Z brings the group back.
- [ ] Open a model made with 0.1.2 (its faces were replaced). Toggle: it says it rebuilt the original faces, and they show. Their texture is the plain default position, which is expected.

### 7. Materials panel integration
- [ ] Pick a different material in the native **Materials** panel: the Anti-Tile panel's Material list follows it.
- [ ] Paint a new textured material into the model while the panel is open: it appears in the list.
- [ ] Select a non-textured material: the panel explains that it needs a texture.

### 8. Errors and warnings
- [ ] Nothing selected, then Randomize: a clear message. The button is greyed out anyway.
- [ ] A texture that isn't seamless (a photo, say) shows the *"may not be seamless"* note.
- [ ] Huge face with a small patch size: the panel says *"That's a lot of patches"*, and Randomize asks before going above about 2,000.
- [ ] **Timing:** how long does a 2,000-patch face take? (The Ruby layout takes about 1 s; SketchUp drawing the split lines is the unknown.)

### 9. Settings
- [ ] Change settings, close and reopen the panel (and SketchUp): the last-used settings come back.
- [ ] **Reset to defaults** restores Random, patch size = texture size (auto), 100%, ±180°, ±8%, seed 1.
- [ ] Type a patch size (e.g. `6'`), then change the texture's size in the Materials panel: the panel keeps 6' and updates "= … × texture" and the preview straight away.
- [ ] Type a patch size in your own units (`10'`, `3m`): it's accepted and shown back with fractions.

### 10. Render check
- [ ] Enscape and Twinmotion: the patches render without visible seams at normal viewing distance. Random mode may show faint seams up close; note how bad they are.

### 11. Windows vs Mac (if you can borrow a Mac)
- [ ] Toolbar icons appear (PNG on Mac, SVG on Windows).
- [ ] The panel opens, the preview draws, and Randomize works.

### 12. SketchUp 2022 (if available)
- [ ] Installs and works. Older than 2022 should show *"needs SketchUp 2022 or newer"* and do nothing else.

## Phase 2 and 3 (later)
These are listed now so the checklist is complete. They'll be filled in when
those phases ship:
- Bake at 2K / 4K / 8K; file size estimate; live preview; seamless repeat of the baked result.
- The baked material appears under Materials > In Model and can be painted, sampled with the eyedropper, edited, colorized and exported.
- PBR material on SketchUp 2025+: normal, roughness and AO maps stay aligned.
- Re-bake from stored settings; observer offers to re-bake when a source texture changes.
