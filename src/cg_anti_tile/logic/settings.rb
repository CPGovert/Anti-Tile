# Anti-Tile - patch settings: defaults and clean-up of whatever the panel sends.
module CGTools
  module AntiTile
    module Settings
      PATCH_DEFAULTS = {
        "mode"        => "random", # "random" or "mirror"
        "patch_tiles" => 3.0,      # patch size as a multiple of the texture tile
        "offset"      => 100,      # % of a tile
        "rotation"    => 180,      # +/- degrees
        "scale"       => 8,        # +/- %
        "seed"        => 1,
      }.freeze

      def self.patch(h)
        h = PATCH_DEFAULTS.merge((h || {}).select { |k, _| PATCH_DEFAULTS.key?(k) })
        num = ->(v, d) { Float(v) rescue d }
        {
          "mode"        => h["mode"].to_s == "mirror" ? "mirror" : "random",
          "patch_tiles" => num.call(h["patch_tiles"], 3.0).clamp(0.25, 100.0),
          "offset"      => num.call(h["offset"], 100).clamp(0, 100),
          "rotation"    => num.call(h["rotation"], 180).clamp(0, 180),
          "scale"       => num.call(h["scale"], 8).clamp(0, 15),
          "seed"        => (Integer(h["seed"]) rescue 1).abs % 1_000_000_000,
        }
      end
    end
  end
end
