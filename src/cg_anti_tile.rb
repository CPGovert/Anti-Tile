# cg_anti_tile.rb - loader for the Anti-Tile extension.
# SketchUp loads this file from the Plugins folder; it only registers the
# extension. The real code is in cg_anti_tile/main.rb and loads when the
# extension is enabled in Extension Manager.

require 'sketchup.rb'
require 'extensions.rb'

module CGTools
  module AntiTile
    PLUGIN_ID  = "cg_anti_tile".freeze
    PLUGIN_DIR = File.join(File.dirname(__FILE__), PLUGIN_ID).freeze

    unless file_loaded?(__FILE__)
      ext = SketchupExtension.new("Anti-Tile", File.join(PLUGIN_ID, "main"))
      ext.description = "Hides texture repetition on big ground surfaces (gravel, grass, asphalt, concrete): random texture patches, and (coming) baked non-repeating materials."
      ext.version   = "0.2.1"
      ext.creator   = "CG Tools"
      ext.copyright = "2026"
      Sketchup.register_extension(ext, true)
      file_loaded(__FILE__)
    end
  end
end
