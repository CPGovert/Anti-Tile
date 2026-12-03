# My Tool - main code. Loaded by ../cg_my_tool.rb when the extension is enabled.
#
# This is a working starting point, not an empty file. It shows the patterns
# the CG Tools extensions use:
#   - a command with an icon on a toolbar, the Extensions menu and right-click
#   - an HtmlDialog panel that talks to Ruby both ways
#   - a version handshake so a stale install is caught (restart SketchUp!)
#   - model changes wrapped in one undo step
#   - data stored on entities in an attribute dictionary (saved with the .skp)
#   - positions measured from geometry in the open group's axes
# Delete what you don't need.

require 'sketchup.rb'
require 'json'

module CGTools
  module MyTool
    VERSION = "0.1.0".freeze      # keep in step with ext.version and ui/app.js
    DICT    = "CGMyTool".freeze   # attribute dictionary on entities / model
    TITLE   = "My Tool".freeze

    # ------------------------------------------------------------------
    # Model helpers

    def self.model
      Sketchup.active_model
    end

    # Groups and component instances in the selection.
    def self.items
      sel = model.selection
      sel.grep(Sketchup::Group) + sel.grep(Sketchup::ComponentInstance)
    end

    # Min and max [x, y, z] of an instance's geometry in the axes of the group
    # being edited. Use this, not transformation.origin: an origin can sit
    # anywhere (rotated / mirrored copies), and positions are reported in
    # model axes even inside an open group.
    def self.local_extents(inst)
      t   = model.edit_transform.inverse * inst.transformation
      pts = (0..7).map { |c| inst.definition.bounds.corner(c).transform(t) }
      xs, ys, zs = pts.map(&:x), pts.map(&:y), pts.map(&:z)
      [[xs.min, ys.min, zs.min], [xs.max, ys.max, zs.max]]
    end

    # Example action: tag the selection and number it left to right.
    # One start/commit pair = one undo step. Pass true as the second argument
    # (transparent) for repeated live updates that shouldn't flood undo.
    def self.number_selection
      list = items
      if list.size < 2
        UI.messagebox("Select two or more groups or components.\n\n" \
                      "If they're inside a group, open that group first (double-click it).")
        return nil
      end
      sorted = list.sort_by { |e| local_extents(e)[0][0] }
      model.start_operation("#{TITLE}: Number", true)
      sorted.each_with_index do |e, i|
        e.name = (i + 1).to_s.rjust(4, "0")
        e.set_attribute(DICT, "index", i + 1)
      end
      model.commit_operation
      Sketchup.status_text = "#{TITLE}: numbered #{sorted.size} objects."
      sorted.size
    rescue StandardError => e
      model.abort_operation
      UI.messagebox("#{TITLE} couldn't finish: #{e.message}")
      nil
    end

    # ------------------------------------------------------------------
    # Panel (HtmlDialog). JS calls Ruby with sketchup.name(args...);
    # Ruby calls JS with js("fn", data) -> App.fn(data).

    def self.panel
      if @dlg && @dlg.visible?
        @dlg.bring_to_front
        return @dlg
      end
      @dlg = UI::HtmlDialog.new(
        dialog_title: TITLE, preferences_key: "#{PLUGIN_ID}_panel",
        width: 420, height: 520, min_width: 320, min_height: 300,
        resizable: true, style: UI::HtmlDialog::STYLE_DIALOG
      )
      @dlg.set_file(File.join(PLUGIN_DIR, "ui", "index.html"))
      cb("ready")  { js("init", state) }
      cb("number") { js("done", { "count" => number_selection }) }
      cb("log")    { |msg| puts "#{TITLE}: #{msg}" }
      @dlg.show
      @dlg
    end

    # Callback with errors reported to the Ruby Console and the panel instead
    # of failing silently.
    def self.cb(name, &blk)
      @dlg.add_action_callback(name) do |_ctx, *args|
        begin
          blk.call(*args)
        rescue StandardError => e
          puts "#{TITLE} #{name}: #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}"
          js("error", "#{name}: #{e.message}")
        end
      end
    end

    def self.js(fn, data = nil)
      return unless @dlg
      @dlg.execute_script("App.#{fn}(#{JSON.generate(data)})")
    end

    def self.state
      { "version" => VERSION, "selected" => items.size }
    end

    # Keep the panel's selection count current.
    class SelectionWatcher < Sketchup::SelectionObserver
      def onSelectionBulkChange(_s) MyTool.js("selection", MyTool.items.size) end
      def onSelectionCleared(_s) MyTool.js("selection", 0) end
    end

    class AppWatcher < Sketchup::AppObserver
      def onNewModel(m) m.selection.add_observer(SelectionWatcher.new) end
      def onOpenModel(m) m.selection.add_observer(SelectionWatcher.new) end
    end

    # ------------------------------------------------------------------
    # Toolbar and menus

    def self.icon(name)
      # SVG looks crisp on Windows; Mac toolbars want PDF/PNG.
      File.join(PLUGIN_DIR, "icons", "#{name}.#{Sketchup.platform == :platform_win ? 'svg' : 'png'}")
    end

    unless file_loaded?(__FILE__)
      cmd = UI::Command.new(TITLE) { panel }
      cmd.small_icon = cmd.large_icon = icon("tool")
      cmd.tooltip = TITLE
      cmd.status_bar_text = "Open the #{TITLE} panel."

      tb = UI::Toolbar.new(TITLE)
      tb.add_item(cmd)
      tb.get_last_state == TB_NEVER_SHOWN ? tb.show : tb.restore

      UI.menu("Extensions").add_item(cmd)
      UI.add_context_menu_handler do |menu|
        menu.add_item("#{TITLE}: Number left to right") { number_selection } if items.size > 1
      end

      Sketchup.add_observer(AppWatcher.new)
      Sketchup.active_model.selection.add_observer(SelectionWatcher.new)
      file_loaded(__FILE__)
    end
  end
end
