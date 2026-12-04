# Anti-Tile - Mode 1: Patch Randomizer (the SketchUp side).
#
# A selected face is replaced by a group of patch faces that exactly cover
# it; each patch gets its own random texture position. The pure geometry
# (cells, cutting them to the face, each patch's mapping) is in logic/.
#
# Everything the group needs to be rebuilt (outline, settings, material) is
# stored on it, so Re-randomize and Edit work later, even after reopening the
# .skp.

module CGTools
  module AntiTile
    module PatchMode
      WARN_PATCHES = 2000
      GROUP_NAME = "Anti-Tile patches".freeze
      # The original face is kept, untouched, on its own tag; only one of
      # these two tags is visible at a time (Toggle, the Tags panel, scenes).
      TAG_ORIGINAL = "Anti-Tile: Original".freeze
      TAG_PATCHES = "Anti-Tile: Patches".freeze

      class UserError < StandardError; end

      # The API reports positions in model axes for the entities the user has
      # open for editing, and in local axes everywhere else. Space converts
      # both ways so the rest of the code always works in local axes.
      class Space
        def initialize(model, entities)
          open = model.active_path && !model.active_path.empty? && entities == model.active_entities
          @to_local = open ? model.edit_transform.inverse : nil
          @to_api = open ? model.edit_transform : nil
        end

        def read(pt)
          pt = pt.transform(@to_local) if @to_local
          [pt.x.to_f, pt.y.to_f, pt.z.to_f]
        end

        def read_vector(v)
          v = v.transform(@to_local) if @to_local
          [v.x.to_f, v.y.to_f, v.z.to_f]
        end

        def write(xyz)
          pt = Geom::Point3d.new(*xyz)
          @to_api ? pt.transform(@to_api) : pt
        end
      end

      # ------------------------------------------------------------------
      # What's selected

      def self.model; Sketchup.active_model end

      def self.patch_group?(e)
        e.is_a?(Sketchup::Group) && e.valid? && e.get_attribute(DICT, "type") == "patch"
      end

      def self.selected_patch_groups
        model.selection.to_a.select { |e| patch_group?(e) }
      end

      def self.selected_instances
        model.selection.to_a.select do |e|
          (e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)) && !patch_group?(e)
        end
      end

      def self.original_face?(f)
        f.get_attribute(DICT, "type") == "original"
      end

      def self.selected_faces
        model.selection.to_a.grep(Sketchup::Face).reject { |f| original_face?(f) }
      end

      # Faces inside a selected group/component: the ones painted with the
      # source material (or unpainted ones when the instance itself carries
      # it). Patch groups already inside are left alone - they aren't faces.
      def self.instance_faces(inst, material)
        faces = inst.definition.entities.to_a.grep(Sketchup::Face).reject { |f| original_face?(f) }
        hit = faces.select { |f| f.material == material || f.back_material == material }
        hit = faces.select { |f| f.material.nil? } if hit.empty? && inst.material == material
        hit
      end

      def self.textured(material)
        material && material.texture ? material : nil
      end

      def self.tile_size(material)
        t = material.texture
        [t.width.to_f, t.height.to_f]
      end

      # ------------------------------------------------------------------
      # Reading a face

      def self.face_data(face, material)
        sp = Space.new(model, face.parent.entities)
        outer = face.outer_loop
        loops = [outer] + face.loops.reject { |l| l == outer }
        loops3d = loops.map { |l| l.vertices.map { |v| sp.read(v.position) } }
        # Normal from the outline itself (exact even in a scaled group),
        # pointing the same way as the face.
        normal = Frame.newell(loops3d[0])
        normal = normal.map(&:-@) if Frame.dot(normal, sp.read_vector(face.normal)) < 0
        front = face.material == material
        back = face.back_material == material
        # Neither side painted with it yet: paint the side that faces up.
        front = true if !front && !back && normal[2] >= -0.1
        back = true if !front && !back
        {
          "loops" => loops3d, "normal" => normal, "sides" => [front, back],
          "keep" => [face.material && face.material.name, face.back_material && face.back_material.name],
        }
      end

      def self.frame_and_loops(data)
        frame = Frame.new(data["loops"][0][0], data["normal"])
        [frame, data["loops"].map { |l| l.map { |p| frame.to2d(p) } }]
      end

      def self.layout_for(data, material, settings)
        frame, loops2d = frame_and_loops(data)
        tw, th = tile_size(material)
        [frame, Layout.build(loops2d, tw, th, Settings.resolve(settings, tw, th))]
      end

      # Cheap count for the "this is a lot" warning (no cells computed).
      def self.estimate(data, material, settings)
        _, loops2d = frame_and_loops(data)
        tw, th = tile_size(material)
        Layout.build(loops2d, tw, th, Settings.resolve(settings, tw, th)).estimate
      end

      # ------------------------------------------------------------------
      # Building

      # The face cut into pieces (pure logic, see logic/patches.rb).
      def self.pieces_for(data, material, settings)
        _, loops2d = frame_and_loops(data)
        tw, th = tile_size(material)
        Patches.build(loops2d, tw, th, Settings.resolve(settings, tw, th))
      end

      # Fill an (empty) patch group from its stored data: every patch is
      # built as its own face (EntitiesBuilder - nothing relies on SketchUp
      # splitting a face), then gets its own texture position. Returns the
      # number of patches.
      def self.fill(group, data, material, settings)
        ents = group.entities
        sp = Space.new(model, ents)
        frame, loops2d = frame_and_loops(data)
        layout, pieces = pieces_for(data, material, settings)
        to3d = ->(ring) { ring.map { |p| sp.write(frame.to3d(p)) } }

        made = []
        failed = 0
        ents.build do |b|
          pieces.each do |pc|
            begin
              f = b.add_face(to3d.call(pc["outer"]), holes: pc["holes"].map(&to3d))
              f ? made << [f, pc["key"]] : failed += 1
            rescue ArgumentError => e
              failed += 1
              puts "Anti-Tile: SketchUp refused one patch (#{e.message})"
            end
          end
        end
        raise UserError, "SketchUp couldn't build the patches for this face." if made.empty?
        puts "Anti-Tile: #{failed} of #{pieces.size} patches couldn't be built (tiny slivers?)" if failed > 0

        flip = Frame.dot(sp.read_vector(made.first[0].normal), data["normal"]) < 0
        front, back = data["sides"]
        keep_f, keep_b = data["keep"].map { |n| n && model.materials[n] }
        skipped = 0
        made.each_with_index do |(f, key), i|
          f.reverse! if flip
          f.material = front ? material : keep_f
          f.back_material = back ? material : keep_b
          map = layout.mapping(key)
          pairs = Layout.uv_pairs(map, layout.anchor(key), layout.patch_size)
          pts = pairs.flat_map { |p2, uv| [sp.write(frame.to3d(p2)), Geom::Point3d.new(uv[0], uv[1], 0)] }
          begin
            f.position_material(material, pts, true) if front
            f.position_material(material, pts, false) if back
          rescue ArgumentError => e # SketchUp refused this patch's mapping: keep the plain one
            skipped += 1
            puts "Anti-Tile: patch #{i} kept its plain mapping (#{e.message})"
            next
          end
          check_mapping(f, sp, frame, map, layout.anchor(key), front) if i.zero?
        end
        puts "Anti-Tile: #{skipped} of #{made.size} patches kept the plain mapping" if skipped > 0

        # Hide every edge except the face's own outline.
        tol = [[0.005, layout.patch_size * 1e-4].min * 2, 1e-4].max
        ents.to_a.grep(Sketchup::Edge).each do |e|
          mid = frame.to2d((0..2).map { |k| (sp.read(e.start.position)[k] + sp.read(e.end.position)[k]) / 2.0 })
          next if Geom2D.on_boundary?(mid, loops2d, tol)
          e.soft = true
          e.smooth = true
        end
        tag = patches_tag
        ents.to_a.each { |e| e.layer = tag if e.respond_to?(:layer=) }
        made.size
      end

      # Read the mapping back from SketchUp and compare. The docs don't
      # promise that a mirrored 3-pair mapping is accepted, so this is the
      # first thing to look at if textures come out wrong.
      def self.check_mapping(face, sp, frame, map, anchor, front)
        @last_check = nil
        uvh = face.get_UVHelper(front, !front)
        probe = [anchor[0] + 7.3, anchor[1] + 3.1]
        q = front ? uvh.get_front_UVQ(sp.write(frame.to3d(probe))) : uvh.get_back_UVQ(sp.write(frame.to3d(probe)))
        got = [q.x / q.z, q.y / q.z]
        want = Layout.uv_at(map, probe)
        off = got.zip(want).map { |g, w| d = (g - w) % 1.0; [d, 1.0 - d].min }.max
        @last_check = off < 1e-3
        puts "Anti-Tile: texture mapping check failed (got #{got.inspect}, wanted #{want.inspect})" unless @last_check
      rescue StandardError => e
        puts "Anti-Tile: couldn't check the texture mapping: #{e.message}"
      end

      def self.last_check; @last_check end

      def self.store(group, data, material, settings, count)
        group.set_attribute(DICT, "type", "patch")
        group.set_attribute(DICT, "version", VERSION)
        group.set_attribute(DICT, "source", material.name)
        group.set_attribute(DICT, "settings", JSON.generate(settings))
        group.set_attribute(DICT, "data", JSON.generate(data))
        group.set_attribute(DICT, "patches", count)
      end

      def self.group_info(group)
        {
          "source" => group.get_attribute(DICT, "source"),
          "settings" => Settings.patch(JSON.parse(group.get_attribute(DICT, "settings") || "{}")),
          "data" => JSON.parse(group.get_attribute(DICT, "data") || "null"),
        }
      end

      # ------------------------------------------------------------------
      # Actions (each is one undo step)

      def self.confirm(msg)
        UI.messagebox(msg, MB_YESNO) == IDYES
      end

      def self.find_material(name)
        m = textured(name && model.materials[name])
        raise UserError, "Pick a material with a texture first (Materials panel or the list in the Anti-Tile panel)." unless m
        m
      end

      def self.warn_if_many(total)
        return true if total <= WARN_PATCHES
        confirm("This will make about #{total} patches, which can slow SketchUp down.\n\n" \
                "Use a bigger patch size for fewer patches. Continue anyway?")
      end

      # Patch-randomize the selection. Returns a summary hash, or nil if the
      # user said no to a warning.
      # source_name: the material the faces are painted with now, when it differs
      # from the one to paint the patches with (Bake: faces painted "Gravel" get
      # "Gravel (Anti-Tile)"). op: false = run inside the caller's operation.
      def self.apply(material_name, settings, source_name: nil, op: true)
        settings = Settings.patch(settings)
        material = find_material(material_name)
        match = source_name ? (model.materials[source_name] || material) : material
        faces = selected_faces
        insts = selected_instances
        if faces.empty? && insts.empty?
          raise UserError, "Select the faces to randomize (or a group/component holding them) first."
        end

        shared = insts.select { |i| i.definition.instances.size > 1 }
        unless shared.empty?
          return nil unless confirm("#{shared.size} of the selected groups/components have copies elsewhere in the model.\n\n" \
                                    "Anti-Tile will make #{shared.size == 1 ? 'it' : 'them'} unique (separate them from the copies) " \
                                    "so only the selected ones change. Continue?")
        end

        datas_before = faces.map { |f| face_data(f, match) } +
                       insts.flat_map { |i| instance_faces(i, match).map { |f| face_data(f, match) } }
        if datas_before.empty?
          raise UserError, "The selected groups/components have no faces painted with \"#{match.name}\". " \
                           "Paint the ground with it first, or open the group and select the faces."
        end
        return nil unless warn_if_many(datas_before.sum { |d| estimate(d, material, settings) })

        model.start_operation("Anti-Tile: Patch Randomize", true) if op
        begin
          shared.each(&:make_unique)
          targets = faces + insts.flat_map { |i| instance_faces(i, match) }
          groups = []
          patches = 0
          targets.each do |face|
            data = face_data(face, match)
            ents = face.parent.entities
            group = ents.add_group
            group.name = GROUP_NAME
            group.layer = face.layer # its own tag still hides it; the contents go on "Patches"
            n = fill(group, data, material, settings)
            store(group, data, material, settings, n)
            keep_original(face, group)
            groups << group
            patches += n
          end
          show(:patches)
          model.commit_operation if op
        rescue StandardError
          model.abort_operation if op
          raise
        end
        model.selection.clear
        model.selection.add(groups)
        model.active_view.invalidate
        save_settings(settings)
        { "faces" => groups.size, "patches" => patches, "check" => last_check }
      end

      # Rebuild selected patch groups. new_seed: true = Re-randomize;
      # otherwise apply `settings` / `material_name` (Edit).
      def self.rebuild(groups, new_seed: false, settings: nil, material_name: nil, op: true)
        groups = groups.select { |g| patch_group?(g) }
        raise UserError, "Select a patch group made by Anti-Tile first." if groups.empty?
        shared = groups.select { |g| g.definition.instances.size > 1 }
        unless shared.empty?
          return nil unless confirm("#{shared.size} of these patch groups are copies sharing one definition.\n\n" \
                                    "Anti-Tile will make them unique so each can be randomized on its own. Continue?")
        end
        plans = groups.map do |g|
          info = group_info(g)
          raise UserError, "This patch group's stored outline is missing - it can't be rebuilt." unless info["data"]
          s = settings ? Settings.patch(settings) : info["settings"]
          s = s.merge("seed" => rand(1..999_999)) if new_seed
          [g, info["data"], find_material(material_name || info["source"]), s]
        end
        return nil unless warn_if_many(plans.sum { |_, d, m, s| estimate(d, m, s) })

        model.start_operation(new_seed ? "Anti-Tile: Re-randomize" : "Anti-Tile: Edit Patches", true) if op
        begin
          shared.each(&:make_unique)
          patches = 0
          plans.each do |g, data, material, s|
            g.entities.clear!
            n = fill(g, data, material, s)
            store(g, data, material, s, n)
            patches += n
          end
          model.commit_operation if op
        rescue StandardError
          model.abort_operation if op
          raise
        end
        model.active_view.invalidate
        { "groups" => plans.size, "patches" => patches, "seed" => plans.first[3]["seed"], "check" => last_check }
      end

      # ------------------------------------------------------------------
      # Original faces: kept, hidden by tag, never edited

      def self.original_tag; model.layers.add(TAG_ORIGINAL) end
      def self.patches_tag; model.layers.add(TAG_PATCHES) end

      # Move the face onto the Original tag (remembering its own tag) and
      # link it with its patch group both ways.
      def self.keep_original(face, group)
        face.set_attribute(DICT, "type", "original")
        face.set_attribute(DICT, "tag", face.layer ? face.layer.name : nil)
        face.layer = original_tag
        group.set_attribute(DICT, "original", face.persistent_id)
      end

      def self.original_of(group)
        pid = group.get_attribute(DICT, "original")
        f = pid && model.find_entity_by_persistent_id(pid)
        f.is_a?(Sketchup::Face) && f.valid? && original_face?(f) ? f : nil
      end

      # Patch groups made before 0.1.3 replaced the face. Rebuild it once
      # from the stored outline (plain texture position) so the toggle works.
      def self.recreate_original(group)
        data = group_info(group)["data"] or return nil
        ents = group.parent.entities
        sp = Space.new(model, ents)
        t = group.transformation
        pts = data["loops"].map { |l| l.map { |p| sp.write(Geom::Point3d.new(*p).transform(t).to_a) } }
        face = nil
        ents.build { |b| face = b.add_face(pts[0], holes: pts[1..]) }
        return nil unless face
        want = Geom::Vector3d.new(*data["normal"]).transform(t)
        face.reverse! if Frame.dot(sp.read_vector(face.normal), [want.x, want.y, want.z]) < 0
        f, b = data["keep"].map { |n| n && model.materials[n] }
        src = model.materials[group.get_attribute(DICT, "source").to_s]
        front, back = data["sides"]
        face.material = front ? src : f
        face.back_material = back ? src : b
        face.set_attribute(DICT, "type", "original")
        face.set_attribute(DICT, "tag", group.layer ? group.layer.name : nil)
        face.layer = original_tag
        tag = patches_tag
        group.entities.to_a.each { |e| e.layer = tag if e.respond_to?(:layer=) }
        group.set_attribute(DICT, "original", face.persistent_id)
        face
      end

      def self.all_patch_groups(ents = model.entities, out = [], seen = {})
        ents.to_a.each do |e|
          next unless e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
          out << e if patch_group?(e)
          d = e.definition
          next if seen[d]
          seen[d] = true
          all_patch_groups(d.entities, out, seen)
        end
        out
      end

      # Which is showing: :patches, :originals (or :patches when untouched).
      def self.showing
        t = model.layers[TAG_PATCHES]
        t && !t.visible? ? :originals : :patches
      end

      def self.show(which)
        patches_tag.visible = which == :patches
        original_tag.visible = which != :patches
      end

      # Model-wide: patches for SketchUp exports, originals for Twinmotion.
      def self.toggle(which = nil)
        which ||= showing == :patches ? :originals : :patches
        model.start_operation(which == :patches ? "Anti-Tile: Show Patches" : "Anti-Tile: Show Originals", true)
        begin
          made = 0
          all_patch_groups.each { |g| made += 1 if !original_of(g) && recreate_original(g) }
          show(which)
          model.commit_operation
        rescue StandardError
          model.abort_operation
          raise
        end
        model.active_view.invalidate
        { "showing" => which.to_s, "recreated" => made }
      end

      # Delete selected patch groups and put their original faces back on
      # their own tags, exactly as they were.
      def self.remove(groups)
        groups = groups.select { |g| patch_group?(g) }
        raise UserError, "Select a patch group made by Anti-Tile first." if groups.empty?
        model.start_operation("Anti-Tile: Remove Patches", true)
        begin
          restored = 0
          groups.each do |g|
            face = original_of(g) || recreate_original(g)
            if face
              name = face.get_attribute(DICT, "tag")
              face.layer = (name && model.layers[name]) || model.layers[0]
              face.delete_attribute(DICT)
              restored += 1
            end
            g.erase!
          end
          model.commit_operation
          model.active_view.invalidate
          { "removed" => groups.size, "restored" => restored }
        rescue StandardError
          model.abort_operation
          raise
        end
      end

      # ------------------------------------------------------------------
      # Settings remembered between sessions

      def self.save_settings(settings)
        Sketchup.write_default(PLUGIN_ID, "patch_settings", JSON.generate(Settings.patch(settings)))
      end

      def self.saved_settings
        Settings.patch(JSON.parse(Sketchup.read_default(PLUGIN_ID, "patch_settings", "{}").to_s))
      rescue JSON::ParserError
        Settings.patch({})
      end
    end
  end
end
