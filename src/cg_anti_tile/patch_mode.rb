# Anti-Tile - Mode 1: Patch Randomizer (the SketchUp side).
#
# A selected face is replaced by a group holding a copy of it. Split lines
# are drawn with Entities#add_line so SketchUp itself cuts the copy into
# patches; each patch then gets its own random texture position. The pure
# geometry (where the lines go, what each patch's mapping is) is in logic/.
#
# Everything the group needs to be rebuilt (outline, settings, material) is
# stored on it, so Re-randomize and Edit work later, even after reopening the
# .skp.

module CGTools
  module AntiTile
    module PatchMode
      WARN_PATCHES = 2000
      GROUP_NAME = "Anti-Tile patches".freeze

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

      def self.selected_faces
        model.selection.to_a.grep(Sketchup::Face)
      end

      # Faces inside a selected group/component: the ones painted with the
      # source material (or unpainted ones when the instance itself carries
      # it). Patch groups already inside are left alone - they aren't faces.
      def self.instance_faces(inst, material)
        faces = inst.definition.entities.to_a.grep(Sketchup::Face)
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
        [frame, Layout.build(loops2d, tw, th, settings)]
      end

      # Cheap count for the "this is a lot" warning (no cells computed).
      def self.estimate(data, material, settings)
        _, loops2d = frame_and_loops(data)
        tw, th = tile_size(material)
        Layout.build(loops2d, tw, th, settings).estimate
      end

      # ------------------------------------------------------------------
      # Building

      # Copy of the face (outline + holes) in `ents`.
      def self.add_face(ents, sp, loops3d)
        pts = loops3d.map { |l| l.map { |p| sp.write(p) } }
        if ents.respond_to?(:build) # SketchUp 2022+: fast, no merging
          face = nil
          ents.build { |b| face = b.add_face(pts[0], holes: pts[1..]) }
          face
        else
          face = ents.add_face(pts[0])
          pts[1..].each { |h| (f = ents.add_face(h)) && f.erase! }
          face
        end
      end

      # Fill an (empty) patch group from its stored data. Returns the number
      # of patches.
      def self.fill(group, data, material, settings)
        ents = group.entities
        sp = Space.new(model, ents)
        frame, layout = layout_for(data, material, settings)
        face = add_face(ents, sp, data["loops"])
        raise UserError, "SketchUp couldn't rebuild the face (is it very small or degenerate?)" unless face
        face.reverse! if Frame.dot(sp.read_vector(face.normal), data["normal"]) < 0
        front, back = data["sides"]
        keep_f, keep_b = data["keep"].map { |n| n && model.materials[n] }
        face.material = front ? material : keep_f
        face.back_material = back ? material : keep_b

        layout.segments.each { |a, b| ents.add_line(sp.write(frame.to3d(a)), sp.write(frame.to3d(b))) }

        faces = ents.to_a.grep(Sketchup::Face)
        skipped = 0
        faces.each_with_index do |f, i|
          key = layout.patch_at(frame.to2d(interior_point(f, sp)))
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
        puts "Anti-Tile: #{skipped} of #{faces.size} patches kept the plain mapping" if skipped > 0
        # Hide every edge except the face's own outline - including any split
        # line SketchUp didn't fully cut.
        _, loops2d = frame_and_loops(data)
        tol = [layout.snap, 0.01].max
        ents.to_a.grep(Sketchup::Edge).each do |e|
          mid = frame.to2d((0..2).map { |k| (sp.read(e.start.position)[k] + sp.read(e.end.position)[k]) / 2.0 })
          next if Geom2D.on_boundary?(mid, loops2d, tol)
          e.soft = true
          e.smooth = true
        end
        faces.size
      end

      # A point well inside a face: centre of its largest triangle.
      def self.interior_point(face, sp)
        mesh = face.mesh(0)
        best = nil
        best_area = -1.0
        (1..mesh.count_polygons).each do |i|
          tri = mesh.polygon_points_at(i).map { |p| sp.read(p) }
          next if tri.size < 3
          u = (0..2).map { |k| tri[1][k] - tri[0][k] }
          v = (0..2).map { |k| tri[2][k] - tri[0][k] }
          c = Frame.cross(u, v)
          area = Math.sqrt(Frame.dot(c, c))
          if area > best_area
            best_area = area
            best = (0..2).map { |k| (tri[0][k] + tri[1][k] + tri[2][k]) / 3.0 }
          end
        end
        best || sp.read(face.vertices.first.position)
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
      def self.apply(material_name, settings)
        settings = Settings.patch(settings)
        material = find_material(material_name)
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

        datas_before = faces.map { |f| face_data(f, material) } +
                       insts.flat_map { |i| instance_faces(i, material).map { |f| face_data(f, material) } }
        if datas_before.empty?
          raise UserError, "The selected groups/components have no faces painted with \"#{material.name}\". " \
                           "Paint the ground with it first, or open the group and select the faces."
        end
        return nil unless warn_if_many(datas_before.sum { |d| estimate(d, material, settings) })

        model.start_operation("Anti-Tile: Patch Randomize", true)
        begin
          shared.each(&:make_unique)
          targets = faces + insts.flat_map { |i| instance_faces(i, material) }
          groups = []
          patches = 0
          targets.each do |face|
            data = face_data(face, material)
            ents = face.parent.entities
            group = ents.add_group
            group.name = GROUP_NAME
            group.layer = face.layer
            edges = face.edges
            face.erase!
            edges.each { |e| e.erase! if e.valid? && e.faces.empty? }
            n = fill(group, data, material, settings)
            store(group, data, material, settings, n)
            groups << group
            patches += n
          end
          model.commit_operation
        rescue StandardError
          model.abort_operation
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
      def self.rebuild(groups, new_seed: false, settings: nil, material_name: nil)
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

        model.start_operation(new_seed ? "Anti-Tile: Re-randomize" : "Anti-Tile: Edit Patches", true)
        begin
          shared.each(&:make_unique)
          patches = 0
          plans.each do |g, data, material, s|
            g.entities.clear!
            n = fill(g, data, material, s)
            store(g, data, material, s, n)
            patches += n
          end
          model.commit_operation
        rescue StandardError
          model.abort_operation
          raise
        end
        model.active_view.invalidate
        { "groups" => plans.size, "patches" => patches, "seed" => plans.first[3]["seed"], "check" => last_check }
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
