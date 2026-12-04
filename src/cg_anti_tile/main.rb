# Anti-Tile - main code. Loaded by ../cg_anti_tile.rb when the extension is
# enabled in Extension Manager.
#
#   logic/        pure Ruby (no SketchUp): random numbers, patch layouts, UV math
#   patch_mode.rb Mode 1, Patch Randomizer: faces -> patch groups
#   bake_mode.rb  Mode 2, Bake: receives the baked image, makes the material
#   ui/           the panel (HtmlDialog)
#
# Bake mode (Mode 2) comes in Phase 2; its toolbar button opens the panel's
# Bake tab, which says so.

require 'sketchup.rb'
require 'json'

module CGTools
  module AntiTile
    VERSION = "0.2.0".freeze     # keep in step with ext.version and ui/app.js
    DICT    = "CGAntiTile".freeze # attribute dictionary on groups / materials
    TITLE   = "Anti-Tile".freeze
    MIN_SU  = 22                  # SketchUp 2022: Entities#build

    %w[logic/rng logic/geom2d logic/frame logic/settings logic/layout logic/patches patch_mode bake_mode].each do |f|
      require File.join(PLUGIN_DIR, f)
    end

    def self.model; Sketchup.active_model end
    def self.supported?; Sketchup.version.to_i >= MIN_SU end

    # ------------------------------------------------------------------
    # Errors: a UserError is a plain message for Chris; anything else is a
    # bug and also goes to the Ruby Console with a backtrace.

    def self.show(msg)
      if @dlg && @dlg.visible?
        js("error", msg)
      else
        UI.messagebox(msg)
      end
    end

    def self.guard(what)
      yield
    rescue PatchMode::UserError => e
      show(e.message)
      nil
    rescue StandardError => e
      puts "#{TITLE} #{what}: #{e.class}: #{e.message}\n#{e.backtrace.first(8).join("\n")}"
      show("#{TITLE} couldn't finish (#{what}): #{e.message}")
      nil
    end

    # ------------------------------------------------------------------
    # Materials

    def self.textured_materials
      model.materials.to_a.select { |m| m.texture }.sort_by { |m| m.display_name.downcase }
    end

    # Materials panel selection first; then whatever the selected faces wear.
    def self.default_material
      cur = model.materials.current
      return cur.name if cur && cur.texture && cur.valid?
      worn = PatchMode.selected_faces.flat_map { |f| [f.material, f.back_material] }.compact.select(&:texture)
      worn.max_by { |m| worn.count(m) }&.name
    end

    def self.material_list
      textured_materials.map do |m|
        w, h = PatchMode.tile_size(m)
        { "name" => m.name, "label" => m.display_name, "tile" => [w, h],
          "size" => "#{Sketchup.format_length(w)} x #{Sketchup.format_length(h)}" }
      end
    end

    # The texture as a data URL for the preview (colorize applied).
    def self.texture_url(name)
      m = model.materials[name.to_s]
      return nil unless m && m.texture
      ext = File.extname(m.texture.filename.to_s).downcase
      ext = ".png" unless %w[.jpg .jpeg .png].include?(ext)
      path = File.join(Sketchup.temp_dir, "cg_anti_tile_preview#{ext}")
      m.texture.write(path, true)
      mime = ext == ".png" ? "image/png" : "image/jpeg"
      "data:#{mime};base64,#{[File.binread(path)].pack('m0')}"
    end

    # ------------------------------------------------------------------
    # What the panel shows

    def self.selection_summary
      groups = PatchMode.selected_patch_groups
      first = groups.first && PatchMode.group_info(groups.first)
      {
        "faces" => PatchMode.selected_faces.size,
        "instances" => PatchMode.selected_instances.size,
        "groups" => groups.size,
        "group" => first && { "source" => first["source"], "settings" => first["settings"],
                              "patches" => groups.first.get_attribute(DICT, "patches") },
      }
    end

    def self.state(tab = "patch")
      {
        "version" => VERSION, "tab" => tab, "su" => Sketchup.version.to_i,
        "materials" => material_list, "current" => default_material,
        "selection" => selection_summary, "showing" => PatchMode.showing.to_s, "bake_selection" => BakeMode.selection_info,
        "settings" => PatchMode.saved_settings, "bake_settings" => saved_bake_settings, "defaults" => Settings::PATCH_DEFAULTS,
      }
    end

    def self.saved_bake_settings
      JSON.parse(Sketchup.read_default(PLUGIN_ID, "bake_settings", "{}").to_s)
    rescue JSON::ParserError
      {}
    end

    PREVIEW_LIMIT = 5000

    # Layout of the biggest selected face (or a sample square) for the preview.
    def self.preview_data(material_name, settings)
      settings = Settings.patch(settings)
      m = PatchMode.textured(model.materials[material_name.to_s])
      return { "error" => "Pick a textured material." } unless m
      tw, th = PatchMode.tile_size(m)
      datas, source = preview_targets(m)
      if datas.empty?
        source = "sample"
        datas = [{ "loops" => [[[0, 0, 0], [10 * tw, 0, 0], [10 * tw, 7 * th, 0], [0, 7 * th, 0]]], "normal" => [0, 0, 1] }]
      end
      main = datas.max_by { |d| Geom2D.face_area(PatchMode.frame_and_loops(d)[1]) }
      _, rough = PatchMode.layout_for(main, m, settings)
      patches = nil
      count = rough.estimate
      if count <= PREVIEW_LIMIT
        layout, pieces = PatchMode.pieces_for(main, m, settings)
        patches = pieces.map { |pc| { "poly" => pc["outer"], "holes" => pc["holes"], "map" => layout.mapping(pc["key"]) } }
        count = pieces.size
      end
      total = datas.sum { |d| d.equal?(main) ? count : PatchMode.estimate(d, m, settings) }
      {
        "source" => source, "loops" => rough.loops, "tile" => [tw, th],
        "patches" => patches, "estimate" => count, "total" => total, "count" => datas.size,
        "patch_size" => rough.patch_size, "patch_text" => Sketchup.format_length(rough.patch_size),
        "warn" => total > PatchMode::WARN_PATCHES,
      }
    end

    def self.preview_targets(m)
      groups = PatchMode.selected_patch_groups
      unless groups.empty?
        return [groups.filter_map { |g| PatchMode.group_info(g)["data"] }, "group"]
      end
      faces = PatchMode.selected_faces + PatchMode.selected_instances.flat_map { |i| PatchMode.instance_faces(i, m) }
      [faces.map { |f| PatchMode.face_data(f, m) }, "faces"]
    end

    # ------------------------------------------------------------------
    # Panel (HtmlDialog). JS calls Ruby with sketchup.name(args...);
    # Ruby calls JS with js("fn", data) -> App.fn(data).

    def self.panel(tab = "patch")
      if @dlg && @dlg.visible?
        js("tab", tab)
        @dlg.bring_to_front
        return @dlg
      end
      @tab = tab
      @dlg = UI::HtmlDialog.new(
        dialog_title: TITLE, preferences_key: "#{PLUGIN_ID}_panel",
        width: 460, height: 860, min_width: 380, min_height: 500,
        resizable: true, style: UI::HtmlDialog::STYLE_DIALOG
      )
      @dlg.set_file(File.join(PLUGIN_DIR, "ui", "index.html"))
      cb("ready") { js("init", state(@tab)) }
      cb("preview") { |json| js("preview", preview_data(*JSON.parse(json).values_at("material", "settings"))) }
      cb("texture") { |name| js("texture", { "name" => name, "url" => texture_url(name) }) }
      cb("length") do |text|
        begin
          js("length", { "inches" => text.to_s.to_l.to_f })
        rescue ArgumentError
          js("length", { "error" => "\"#{text}\" isn't a length SketchUp understands." })
        end
      end
      cb("apply") do |json|
        a = JSON.parse(json)
        r = PatchMode.apply(a["material"], a["settings"])
        js("done", r.merge("action" => "apply")) if r
        js("selection", selection_summary)
      end
      cb("rerandomize") do
        r = PatchMode.rebuild(PatchMode.selected_patch_groups, new_seed: true)
        js("done", r.merge("action" => "rerandomize")) if r
        js("selection", selection_summary)
      end
      cb("update") do |json|
        a = JSON.parse(json)
        r = PatchMode.rebuild(PatchMode.selected_patch_groups, settings: a["settings"], material_name: a["material"])
        js("done", r.merge("action" => "update")) if r
        js("selection", selection_summary)
      end
      cb("toggle") { |which| toggle_now(%w[patches originals].include?(which) ? which.to_sym : nil) }
      cb("remove") do
        r = PatchMode.remove(PatchMode.selected_patch_groups)
        js("done", r.merge("action" => "remove"))
        js("selection", selection_summary)
      end
      # Bake: source texture, then the JPG in acked chunks, then finish.
      cb("bakeSource") { |name| js("bakeSource", BakeMode.source_info(name).merge("url" => texture_url(name))) }
      cb("bakeSelection") { js("bakeSelection", BakeMode.selection_info) }
      cb("bakeStart") { |json| BakeMode.start(JSON.parse(json)); js("bakeAck", -1) }
      cb("bakeChunk") { |i, data| js("bakeAck", BakeMode.chunk(i, data)) }
      cb("bakeCancel") { BakeMode.cancel }
      cb("bakeFinish") do |json|
        r = BakeMode.finish(JSON.parse(json))
        js("bakeDone", r)
        js("materials", { "materials" => material_list, "current" => default_material })
        js("selection", selection_summary)
        js("bakeSelection", BakeMode.selection_info)
      end
      cb("bakeSave") { |json| Sketchup.write_default(PLUGIN_ID, "bake_settings", json) }
      cb("save") { |json| PatchMode.save_settings(JSON.parse(json)) }
      cb("log") { |msg| puts "#{TITLE}: #{msg}" }
      @dlg.show
      @dlg
    end

    # Callback with errors reported to the Ruby Console and the panel instead
    # of failing silently.
    def self.cb(name, &blk)
      @dlg.add_action_callback(name) do |_ctx, *args|
        begin
          blk.call(*args)
        rescue PatchMode::UserError => e
          BakeMode.cancel if name.start_with?("bake")
          js("error", e.message)
        rescue StandardError => e
          puts "#{TITLE} #{name}: #{e.class}: #{e.message}\n#{e.backtrace.first(8).join("\n")}"
          js("error", "#{name}: #{e.message}")
        end
      end
    end

    def self.js(fn, data = nil)
      return unless @dlg
      @dlg.execute_script("App.#{fn}(#{JSON.generate(data)})")
    end

    def self.panel_open?; @dlg && @dlg.visible? end

    # ------------------------------------------------------------------
    # Commands

    def self.edit_command
      if PatchMode.selected_patch_groups.empty?
        UI.messagebox("Select a patch group made by Anti-Tile (click it once), then use Re-randomize / Edit.\n\n" \
                      "To make one, select a ground face and use Patch Randomize.")
      else
        panel("patch")
      end
    end

    def self.rerandomize_now
      guard("re-randomize") do
        r = PatchMode.rebuild(PatchMode.selected_patch_groups, new_seed: true)
        Sketchup.status_text = "#{TITLE}: re-randomized #{r['groups']} group(s), seed #{r['seed']}." if r
        js("selection", selection_summary) if panel_open?
      end
    end

    def self.toggle_now(which = nil)
      r = PatchMode.toggle(which)
      word = r["showing"] == "patches" ? "patches (for SketchUp exports)" : "original faces (for Twinmotion / Enscape)"
      extra = r["recreated"] > 0 ? " Rebuilt #{r['recreated']} original face(s) for groups made before 0.1.3." : ""
      Sketchup.status_text = "#{TITLE}: showing #{word}.#{extra}"
      js("showing", r) if panel_open?
      r
    end

    def self.remove_now
      guard("remove patches") do
        r = PatchMode.remove(PatchMode.selected_patch_groups)
        Sketchup.status_text = "#{TITLE}: removed #{r['removed']} patch group(s); original faces restored."
        js("selection", selection_summary) if panel_open?
      end
    end

    # ------------------------------------------------------------------
    # Observers: keep the panel in step with the selection and the native
    # Materials panel.

    class SelectionWatcher < Sketchup::SelectionObserver
      def push
        return unless AntiTile.panel_open?
        AntiTile.js("selection", AntiTile.selection_summary)
        AntiTile.js("bakeSelection", BakeMode.selection_info)
      end
      def onSelectionBulkChange(_s) push end
      def onSelectionCleared(_s) push end
      def onSelectionAdded(_s, _e) push end
      def onSelectionRemoved(_s, _e) push end
    end

    class MaterialsWatcher < Sketchup::MaterialsObserver
      def push
        return unless AntiTile.panel_open?
        AntiTile.js("materials", { "materials" => AntiTile.material_list, "current" => AntiTile.default_material })
      end
      def onMaterialSetCurrent(_ms, _m) push end
      def onMaterialAdd(_ms, _m) push end
      def onMaterialRemove(_ms, _m) push end
      def onMaterialChange(_ms, _m) push end
    end

    class AppWatcher < Sketchup::AppObserver
      def watch(m)
        m.selection.add_observer(SelectionWatcher.new)
        m.materials.add_observer(MaterialsWatcher.new)
      end
      def onNewModel(m) watch(m) end
      def onOpenModel(m) watch(m) end
    end

    # ------------------------------------------------------------------
    # Toolbar and menus

    def self.icon(name)
      # SVG looks crisp on Windows; Mac toolbars want PDF/PNG.
      File.join(PLUGIN_DIR, "icons", "#{name}.#{Sketchup.platform == :platform_win ? 'svg' : 'png'}")
    end

    def self.command(text, icon_name, tip, &blk)
      c = UI::Command.new(text, &blk)
      c.small_icon = c.large_icon = icon(icon_name)
      c.tooltip = text
      c.status_bar_text = tip
      c
    end

    def self.context_menu(menu)
      groups = PatchMode.selected_patch_groups
      ground = !PatchMode.selected_faces.empty? || !PatchMode.selected_instances.empty?
      return unless ground || !groups.empty? || model.layers[PatchMode::TAG_PATCHES]
      menu.add_separator
      if ground
        menu.add_item("#{TITLE}: Patch Randomize...") { panel("patch") }
        menu.add_item("#{TITLE}: Bake Non-Repeating Material...") { panel("bake") }
      end
      unless groups.empty?
        menu.add_item("#{TITLE}: Re-randomize") { rerandomize_now }
        menu.add_item("#{TITLE}: Edit Settings...") { panel("patch") }
        menu.add_item("#{TITLE}: Bake Non-Repeating Material...") { panel("bake") } unless ground
        menu.add_item("#{TITLE}: Remove Patches (restore original)") { remove_now }
      end
      menu.add_item("#{TITLE}: Toggle Originals / Patches") { guard("toggle") { toggle_now } } if model.layers[PatchMode::TAG_PATCHES]
    end

    unless file_loaded?(__FILE__)
      if supported?
        cmds = [
          command("Patch Randomize", "patch", "Split the selected faces into patches with random texture positions.") { panel("patch") },
          command("Bake Non-Repeating Material", "bake", "Make a new material whose texture doesn't visibly repeat.") { panel("bake") },
          command("Re-randomize / Edit", "rerandom", "Change the settings or seed of a selected Anti-Tile patch group.") { edit_command },
          command("Toggle Originals / Patches", "toggle", "Show the patches (SketchUp exports) or the untouched original faces (Twinmotion, Enscape).") { guard("toggle") { toggle_now } },
        ]
        tb = UI::Toolbar.new(TITLE)
        cmds.each { |c| tb.add_item(c) }
        tb.get_last_state == TB_NEVER_SHOWN ? tb.show : tb.restore

        sub = UI.menu("Extensions").add_submenu(TITLE)
        cmds.each { |c| sub.add_item(c) }
        sub.add_separator
        sub.add_item("Re-randomize Selected Patch Groups") { rerandomize_now }
        sub.add_item("Show Patches") { guard("toggle") { toggle_now(:patches) } }
        sub.add_item("Show Original Faces") { guard("toggle") { toggle_now(:originals) } }
        sub.add_item("Remove Selected Patch Groups (restore original)") { remove_now }

        UI.add_context_menu_handler { |menu| context_menu(menu) }

        Sketchup.add_observer(AppWatcher.new)
        AppWatcher.new.watch(Sketchup.active_model)
      else
        UI.messagebox("#{TITLE} needs SketchUp 2022 or newer (this is SketchUp 20#{Sketchup.version.to_i}).")
      end
      file_loaded(__FILE__)
    end
  end
end
