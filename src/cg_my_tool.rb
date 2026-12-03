# cg_my_tool.rb - loader for the My Tool extension.
# SketchUp loads this file from the Plugins folder; it only registers the
# extension. The real code is in cg_my_tool/main.rb and loads when the
# extension is enabled in Extension Manager.

require 'sketchup.rb'
require 'extensions.rb'

module CGTools
  module MyTool
    PLUGIN_ID  = "cg_my_tool".freeze
    PLUGIN_DIR = File.join(File.dirname(__FILE__), PLUGIN_ID).freeze

    unless file_loaded?(__FILE__)
      ext = SketchupExtension.new("My Tool", File.join(PLUGIN_ID, "main"))
      ext.description = "One sentence on what My Tool does, shown in Extension Manager."
      ext.version   = "0.1.0"
      ext.creator   = "CG Tools"
      ext.copyright = "2026"
      Sketchup.register_extension(ext, true)
      file_loaded(__FILE__)
    end
  end
end
