# Anti-Tile - seeded random numbers (pure Ruby, no SketchUp).
#
# Not a sequence generator: every value is a hash of (seed, i, j, channel),
# so a patch's random numbers depend only on where it is, never on the order
# faces are processed in. The same function is ported to JavaScript for the
# bake (Phase 2) - keep the two identical (see tests/logic_test.rb vectors).
module CGTools
  module AntiTile
    module Rng
      MASK = 0xFFFFFFFF

      # 32-bit integer mix ("lowbias32", Chris Wellons) - good avalanche, cheap.
      def self.mix(x)
        x &= MASK
        x ^= x >> 16
        x = (x * 0x7feb352d) & MASK
        x ^= x >> 15
        x = (x * 0x846ca68b) & MASK
        x ^= x >> 16
        x
      end

      # Integer hash of a seed and up to three integer coordinates.
      def self.hash(seed, i = 0, j = 0, k = 0)
        h = mix(seed.to_i + 0x6A09E667)
        h = mix(h ^ ((i.to_i * 0x9E3779B1) & MASK))
        h = mix(h ^ ((j.to_i * 0x85EBCA77) & MASK))
        mix(h ^ ((k.to_i * 0xC2B2AE3D) & MASK))
      end

      # Float in [0, 1).
      def self.float(seed, i = 0, j = 0, k = 0)
        hash(seed, i, j, k) / 4294967296.0
      end

      # Float in [-1, 1).
      def self.signed(seed, i = 0, j = 0, k = 0)
        float(seed, i, j, k) * 2.0 - 1.0
      end

      # Integer in lo..hi (inclusive).
      def self.int(seed, lo, hi, i = 0, j = 0, k = 0)
        lo + (float(seed, i, j, k) * (hi - lo + 1)).floor.clamp(0, hi - lo)
      end
    end
  end
end
