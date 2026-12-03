# Anti-Tile - patch settings: defaults and clean-up of whatever the panel sends.
module CGTools
  module AntiTile
    module Settings
      PATCH_DEFAULTS = {
        "mode"        => "random", # "random" or "mirror"
        "patch_size"  => nil,      # patch size in inches; nil = automatic (patch_tiles x texture)
        "patch_tiles" => 1.0,      # automatic size, as a multiple of the texture
        "offset"      => 100,      # % of a tile
        "rotation"    => 180,      # +/- degrees
        "scale"       => 8,        # +/- %
        "seed"        => 1,
      }.freeze

      # The settings the layout uses: a typed patch size (a length) becomes a
      # multiple of this material's texture, so the size stays what was typed
      # even if the texture's size is changed later.
      def self.resolve(settings, tile_w, tile_h)
        s = patch(settings)
        return s unless s["patch_size"]
        s.merge("patch_tiles" => (s["patch_size"] / [tile_w, tile_h].max).clamp(0.01, 1000.0))
      end

      def self.patch(h)
        h = PATCH_DEFAULTS.merge((h || {}).select { |k, _| PATCH_DEFAULTS.key?(k) })
        num = ->(v, d) { Float(v) rescue d }
        {
          "mode"        => h["mode"].to_s == "mirror" ? "mirror" : "random",
          "patch_size"  => (v = (Float(h["patch_size"]) rescue nil)) && v > 0 ? v : nil,
          "patch_tiles" => num.call(h["patch_tiles"], 1.0).clamp(0.1, 100.0),
          "offset"      => num.call(h["offset"], 100).clamp(0, 100),
          "rotation"    => num.call(h["rotation"], 180).clamp(0, 180),
          "scale"       => num.call(h["scale"], 8).clamp(0, 15),
          "seed"        => (Integer(h["seed"]) rescue 1).abs % 1_000_000_000,
        }
      end
    end
  end
end
