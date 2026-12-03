# Anti-Tile - patch layouts (pure Ruby, no SketchUp).
#
#   layout = Layout.build(loops2d, tile_w, tile_h, settings)
#   layout.segments        -> split lines, already clipped to the face (holes too)
#   layout.patch_at(p)     -> key of the patch containing point p
#   layout.mapping(key)    -> [a, b, c, d, e, f]: u = a*x + b*y + e, v = c*x + d*y + f
#   layout.patches         -> [{ key, poly, map }] for the panel preview
#   layout.estimate        -> rough patch count, for the "this is a lot" warning
#
# UV units: 1.0 = one repeat of the texture (tile_w / tile_h are the material's
# real-world texture size in model inches).
require_relative "rng"
require_relative "geom2d"

module CGTools
  module AntiTile
    module Layout
      def self.build(loops, tile_w, tile_h, settings)
        cls = settings["mode"] == "mirror" ? MirrorLayout : RandomLayout
        cls.new(loops, tile_w.to_f, tile_h.to_f, settings)
      end

      class Base
        attr_reader :loops, :tile_w, :tile_h, :settings, :seed

        def initialize(loops, tile_w, tile_h, settings)
          raise ArgumentError, "texture size must be positive" unless tile_w > 0 && tile_h > 0
          @loops, @tile_w, @tile_h, @settings = loops, tile_w, tile_h, settings
          @seed = settings["seed"].to_i
          @bounds = Geom2D.bounds(loops)
        end

        def area; Geom2D.face_area(@loops) end

        # Tolerances: SketchUp merges points closer than 0.001"; stay well clear.
        def snap; [0.05, patch_size * 0.01].min end
        def min_len; snap end

        def clip(a, b) Geom2D.clip_segment(a, b, @loops, snap: snap, min_len: min_len) end
      end

      # Voronoi cells around jittered grid points: irregular, no straight runs.
      class RandomLayout < Base
        JITTER = 0.9
        REACH = 3 # neighbours that can share an edge with a cell (see #cell)

        def patch_size; @settings["patch_tiles"] * [@tile_w, @tile_h].max end

        def initialize(*a)
          super
          s = patch_size
          @ox = Rng.float(@seed, 0, 0, 101) * s
          @oy = Rng.float(@seed, 0, 0, 102) * s
        end

        def seed_point(i, j)
          s = patch_size
          [@ox + (i + 0.5 + JITTER * (Rng.float(@seed, i, j, 0) - 0.5)) * s,
           @oy + (j + 0.5 + JITTER * (Rng.float(@seed, i, j, 1) - 0.5)) * s]
        end

        def grid_index(p)
          [((p[0] - @ox) / patch_size).floor, ((p[1] - @oy) / patch_size).floor]
        end

        # Every point is within sqrt(2) * size of the seed in its own grid
        # square, so a cell lies within that radius of its seed and its
        # neighbours are at most 2 * sqrt(2) * size away: 3 grid steps.
        def cell(i, j)
          s = patch_size
          px, py = seed_point(i, j)
          r = 2.0 * s
          poly = [[px - r, py - r, nil], [px + r, py - r, nil], [px + r, py + r, nil], [px - r, py + r, nil]]
          (-REACH..REACH).each do |di|
            (-REACH..REACH).each do |dj|
              next if di.zero? && dj.zero?
              qx, qy = seed_point(i + di, j + dj)
              nx = qx - px
              ny = qy - py
              poly = Geom2D.clip_half_plane(poly, nx, ny, nx * px + ny * py + (nx * nx + ny * ny) / 2.0, [i + di, j + dj])
            end
          end
          poly
        end

        def cell_range
          s = patch_size
          xmin, ymin, xmax, ymax = @bounds
          i0, j0 = grid_index([xmin - 1.5 * s, ymin - 1.5 * s])
          i1, j1 = grid_index([xmax + 1.5 * s, ymax + 1.5 * s])
          [i0..i1, j0..j1]
        end

        def each_cell
          ir, jr = cell_range
          ir.each { |i| jr.each { |j| yield i, j, cell(i, j) } }
        end

        def segments
          out = []
          each_cell do |i, j, poly|
            poly.each_with_index do |v, k|
              tag = v[2]
              next unless tag && (tag <=> [i, j]) > 0 # each shared edge once
              w = poly[(k + 1) % poly.size]
              out.concat(clip([v[0], v[1]], [w[0], w[1]]))
            end
          end
          out
        end

        def patch_at(p)
          gi, gj = grid_index(p)
          best = nil
          bd = Float::INFINITY
          (-REACH..REACH).each do |di|
            (-REACH..REACH).each do |dj|
              q = seed_point(gi + di, gj + dj)
              d = (q[0] - p[0])**2 + (q[1] - p[1])**2
              if d < bd
                bd = d
                best = [gi + di, gj + dj]
              end
            end
          end
          best
        end

        # Rotate and scale about the patch's own centre, then slide.
        def mapping(key)
          i, j = key
          cx, cy = seed_point(i, j)
          th = @settings["rotation"].to_f * Rng.signed(@seed, i, j, 2) * Math::PI / 180.0
          sc = 1.0 + @settings["scale"].to_f / 100.0 * Rng.signed(@seed, i, j, 3)
          ou = @settings["offset"].to_f / 100.0 * Rng.float(@seed, i, j, 4)
          ov = @settings["offset"].to_f / 100.0 * Rng.float(@seed, i, j, 5)
          a = Math.cos(th) / (sc * @tile_w)
          b = -Math.sin(th) / (sc * @tile_w)
          c = Math.sin(th) / (sc * @tile_h)
          d = Math.cos(th) / (sc * @tile_h)
          [a, b, c, d, cx / @tile_w + ou - a * cx - b * cy, cy / @tile_h + ov - c * cx - d * cy]
        end

        def anchor(key) seed_point(*key) end

        def patches
          xmin, ymin, xmax, ymax = @bounds
          out = []
          each_cell do |i, j, poly|
            xs = poly.map(&:first)
            ys = poly.map { |v| v[1] }
            next if xs.max < xmin || xs.min > xmax || ys.max < ymin || ys.min > ymax
            out << { "key" => [i, j], "poly" => poly.map { |v| [v[0], v[1]] }, "map" => mapping([i, j]) }
          end
          out
        end

        def estimate
          s = patch_size
          (area / (s * s) + Geom2D.perimeter(@loops) / (2.0 * s) + 1).round
        end
      end

      # Mirror-only: whole columns of tiles flip left/right, whole rows flip
      # up/down. On a seamless texture every tile edge matches, so there are
      # no seams. (Flips can't vary block by block: two side-by-side blocks
      # with different up/down flips would break along their shared edge.)
      class MirrorLayout < Base
        def patch_size; @settings["patch_tiles"] * [@tile_w, @tile_h].max end

        def initialize(*a)
          super
          xmin, ymin, xmax, ymax = @bounds
          @cols = stripes(xmin / @tile_w, xmax / @tile_w, 0)
          @rows = stripes(ymin / @tile_h, ymax / @tile_h, 1)
        end

        # [[start_tile, end_tile, flip], ...] covering lo..hi, anchored at tile
        # 0 (the face's first corner) so the result doesn't depend on extents.
        # Neighbours with the same flip are merged: no line between them.
        def stripes(lo, hi, axis)
          k = @settings["patch_tiles"]
          wlo = [1, (k * 0.5).round].max
          whi = [wlo, (k * 1.5).round].max
          list = []
          x = 0
          n = 0
          while x < hi + 1
            w = Rng.int(@seed, wlo, whi, n, axis, 10)
            list << [x, x + w, Rng.float(@seed, n, axis, 11) < 0.5]
            x += w
            n += 1
          end
          x = 0
          n = -1
          while x > lo - 1
            w = Rng.int(@seed, wlo, whi, n, axis, 10)
            list.unshift([x - w, x, Rng.float(@seed, n, axis, 11) < 0.5])
            x -= w
            n -= 1
          end
          list.each_with_object([]) do |s, out|
            if out.any? && out.last[2] == s[2]
              out.last[1] = s[1]
            else
              out << s.dup
            end
          end
        end

        def find(list, t) list.index { |s| t < s[1] } || list.size - 1 end

        def segments
          xmin, ymin, xmax, ymax = @bounds
          out = []
          @cols[1..].each { |c| x = c[0] * @tile_w; out.concat(clip([x, ymin - 1], [x, ymax + 1])) if x > xmin && x < xmax }
          @rows[1..].each { |r| y = r[0] * @tile_h; out.concat(clip([xmin - 1, y], [xmax + 1, y])) if y > ymin && y < ymax }
          out
        end

        def patch_at(p) [find(@cols, p[0] / @tile_w), find(@rows, p[1] / @tile_h)] end

        def mapping(key)
          fu = @cols[key[0]][2] ? -1.0 : 1.0
          fv = @rows[key[1]][2] ? -1.0 : 1.0
          [fu / @tile_w, 0.0, 0.0, fv / @tile_h, 0.0, 0.0]
        end

        def anchor(key)
          c = @cols[key[0]]
          r = @rows[key[1]]
          [(c[0] + c[1]) / 2.0 * @tile_w, (r[0] + r[1]) / 2.0 * @tile_h]
        end

        def patches
          xmin, ymin, xmax, ymax = @bounds
          out = []
          @cols.each_with_index do |c, ci|
            x0 = [c[0] * @tile_w, xmin].max
            x1 = [c[1] * @tile_w, xmax].min
            next if x1 <= x0
            @rows.each_with_index do |r, ri|
              y0 = [r[0] * @tile_h, ymin].max
              y1 = [r[1] * @tile_h, ymax].min
              next if y1 <= y0
              out << { "key" => [ci, ri], "poly" => [[x0, y0], [x1, y0], [x1, y1], [x0, y1]], "map" => mapping([ci, ri]) }
            end
          end
          out
        end

        def estimate; patches.size end
      end

      # Three [model2d, uv] pairs that pin an affine mapping (rotation, scale,
      # mirror, slide) - the input Face#position_material wants (6 points).
      def self.uv_pairs(map, anchor, size)
        a, b, c, d, e, f = map
        [anchor, [anchor[0] + size, anchor[1]], [anchor[0], anchor[1] + size]].map do |p|
          [p, [a * p[0] + b * p[1] + e, c * p[0] + d * p[1] + f]]
        end
      end

      def self.uv_at(map, p)
        a, b, c, d, e, f = map
        [a * p[0] + b * p[1] + e, c * p[0] + d * p[1] + f]
      end
    end
  end
end
