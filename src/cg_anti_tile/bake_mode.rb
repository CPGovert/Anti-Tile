# Anti-Tile - Mode 2, Bake Non-Repeating Material: the SketchUp side.
#
# The panel (ui/bake.js) does the image work. Ruby sends it the source
# texture, receives the finished JPG in ~2 MB base64 chunks (acking each one
# so the panel never runs ahead), writes it to a file, creates a new material
# from it at the right size, and patches the selected faces with it - all in
# one undo step. The source material is never changed.
require "json"

module CGTools
  module AntiTile
    module BakeMode
      PM = PatchMode
      UserError = PatchMode::UserError
      SUFFIX = " (Anti-Tile)".freeze

      def self.model; Sketchup.active_model end

      # What the panel needs to know about a source material.
      def self.source_info(name)
        m = model.materials[name.to_s]
        return { "name" => name, "error" => "Pick a material with a texture." } unless m && m.texture
        t = m.texture
        tw, th = PM.tile_size(m)
        {
          "name" => m.name, "tile" => [tw, th], "px" => [t.image_width, t.image_height],
          "tile_text" => "#{Sketchup.format_length(tw)} × #{Sketchup.format_length(th)}",
          "baked" => m.get_attribute(DICT, "type") == "bake",
        }
      end

      # Selected ground for the summary line: total area (sq in) and the
      # biggest extent (in), so the panel can estimate patches and preview.
      def self.selection_info
        faces = PM.selected_faces
        PM.selected_instances.each { |i| faces += i.definition.entities.to_a.grep(Sketchup::Face).reject { |f| PM.original_face?(f) } }
        groups = PM.selected_patch_groups
        area = faces.sum(&:area)
        boxes = (faces + groups).map(&:bounds)
        extent = boxes.map { |b| [b.width, b.height, b.depth].max }.max || 0
        groups.each { |g| area += g.entities.to_a.grep(Sketchup::Face).sum(&:area) }
        { "faces" => faces.size, "groups" => groups.size, "area" => area.to_f, "extent" => extent.to_f }
      end

      # ------------------------------------------------------------------
      # Receiving the image

      def self.folder
        dir = File.join(Sketchup.temp_dir, "cg_anti_tile")
        Dir.mkdir(dir) unless File.directory?(dir)
        dir
      end

      def self.start(meta)
        n = meta["chunks"].to_i
        raise UserError, "Nothing to receive." if n < 1
        path = File.join(folder, "bake_#{Time.now.strftime('%Y%m%d_%H%M%S')}_#{rand(1000)}.jpg")
        File.binwrite(path, "")
        @job = { "path" => path, "chunks" => n, "got" => 0, "bytes" => meta["bytes"].to_i }
      end

      # Chunks must arrive in order; each one is acknowledged by the caller.
      def self.chunk(index, data)
        raise UserError, "The bake transfer was interrupted - please bake again." unless @job
        i = index.to_i
        raise UserError, "Bake transfer out of order (got part #{i + 1}, expected #{@job['got'] + 1})." unless i == @job["got"]
        File.open(@job["path"], "ab") { |f| f.write(data.to_s.unpack1("m")) }
        @job["got"] += 1
        i
      end

      def self.received?
        @job && @job["got"] == @job["chunks"] && File.size(@job["path"]) == @job["bytes"]
      end

      def self.cancel
        File.delete(@job["path"]) if @job && File.exist?(@job["path"])
        @job = nil
      end

      # ------------------------------------------------------------------
      # Material + patches

      # args: { "source" => name, "bake" => {tiles, outSize, seed, ...},
      #         "patch" => patch settings }
      def self.finish(args)
        raise UserError, "The baked image didn't arrive completely - please bake again." unless received?
        src = PM.find_material(args["source"])
        bake = args["bake"] || {}
        tiles = bake["tiles"].to_f
        raise UserError, "Bad bake size." unless tiles > 0
        tw, th = PM.tile_size(src)
        w, h = tw * tiles, th * tiles
        path = @job["path"]
        @job = nil

        groups = PM.selected_patch_groups
        ground = !PM.selected_faces.empty? || !PM.selected_instances.empty?
        model.start_operation("Anti-Tile: Bake Material", true)
        begin
          base = src.name.sub(/ \(Anti-Tile[^)]*\)\z/, "")
          mat = model.materials.add(base + SUFFIX)
          mat.texture = [path, w, h]
          mat.set_attribute(DICT, "type", "bake")
          mat.set_attribute(DICT, "version", VERSION)
          mat.set_attribute(DICT, "source", src.name)
          mat.set_attribute(DICT, "bake", JSON.generate(bake))
          result = { "material" => mat.name, "size" => [w, h], "size_text" => Sketchup.format_length(w) }
          if !groups.empty?
            r = PM.rebuild(groups, settings: args["patch"], material_name: mat.name, op: false)
            result.merge!("applied" => !r.nil?, "groups" => groups.size, "patches" => r && r["patches"])
          elsif ground
            r = PM.apply(mat.name, args["patch"], source_name: src.name, op: false)
            result.merge!("applied" => !r.nil?, "faces" => r && r["faces"], "patches" => r && r["patches"])
          else
            result["applied"] = false
          end
          model.materials.current = mat
          model.commit_operation
          model.active_view.invalidate
          result
        rescue StandardError
          model.abort_operation
          raise
        end
      end
    end
  end
end
