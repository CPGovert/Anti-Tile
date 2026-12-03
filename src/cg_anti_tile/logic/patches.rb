# Anti-Tile - cut a layout's cells to the face's exact shape (pure Ruby).
#
#   layout, pieces = Patches.build(loops2d, tile_w, tile_h, settings)
#   pieces -> [{ "key" => cell key, "outer" => [[x, y], ...] (CCW),
#                "holes" => [[[x, y], ...] (CW), ...] }, ...]
#
# Each piece becomes one SketchUp face, built directly (EntitiesBuilder), so
# nothing depends on SketchUp splitting a face along drawn lines. Shared
# corners are welded to identical coordinates, so neighbouring pieces share
# their edges exactly. The result is checked: pieces must add up to the
# face's area, otherwise the layout is nudged a hair and cut again.
require_relative "geom2d"
require_relative "layout"

module CGTools
  module AntiTile
    module Patches
      class Degenerate < StandardError; end

      ATTEMPTS = 5

      module_function

      def build(loops2d, tile_w, tile_h, settings)
        loops = orient(loops2d)
        edges = face_edges(loops)
        area = Geom2D.face_area(loops)
        xmin, ymin, xmax, ymax = Geom2D.bounds(loops)
        extent = [xmax - xmin, ymax - ymin].max
        tol = 1e-7 * extent + 1e-9
        slack = 1e-6 * area + tol * Geom2D.perimeter(loops)
        ATTEMPTS.times do |n|
          layout = Layout.build(loops, tile_w, tile_h, settings, nudge: n)
          pieces = []
          begin
            layout.cells.each do |key, poly|
              cut(poly, loops, edges, tol).each { |pc| pieces << pc.merge("key" => key) }
            end
          rescue Degenerate
            next
          end
          got = pieces.sum { |pc| piece_area(pc) }
          next unless (got - area).abs <= slack
          return [layout, weld(pieces, [0.005, layout.patch_size * 1e-4].min)]
        end
        raise ArgumentError, "couldn't cut this face into patches cleanly (very thin or overlapping edges?)"
      end

      def piece_area(pc)
        Geom2D.signed_area(pc["outer"]) + pc["holes"].sum { |h| Geom2D.signed_area(h) }
      end

      # Outer loop counter-clockwise, holes clockwise: the face is on the left.
      def orient(loops)
        loops.each_with_index.map do |l, i|
          l = l.map { |p| [p[0].to_f, p[1].to_f] }
          a = Geom2D.signed_area(l)
          (i.zero? ? a < 0 : a > 0) ? l.reverse : l
        end
      end

      def face_edges(loops)
        loops.flat_map do |l|
          l.each_with_index.map do |a, i|
            b = l[(i + 1) % l.size]
            [a, b, [a[0], b[0]].min, [a[1], b[1]].min, [a[0], b[0]].max, [a[1], b[1]].max]
          end
        end
      end

      # The part of a convex CCW cell inside the face, as pieces.
      def cut(cell, loops, edges, tol)
        xs = cell.map(&:first)
        ys = cell.map(&:last)
        bx0 = xs.min - tol
        by0 = ys.min - tol
        bx1 = xs.max + tol
        by1 = ys.max + tol
        near = edges.select { |e| e[4] >= bx0 && e[2] <= bx1 && e[5] >= by0 && e[3] <= by1 }
        if near.empty? # no face edge anywhere near: all in or all out
          c = [xs.sum / xs.size, ys.sum / ys.size]
          return Geom2D.inside_face?(c, loops) ? [{ "outer" => cell, "holes" => [] }] : []
        end

        segs = []
        near.each do |a, b|
          s = clip_to_convex(a, b, cell, tol)
          segs << s if s
        end
        cell.each_with_index do |p, k|
          q = cell[(k + 1) % cell.size]
          segs.concat(inside_parts(p, q, near, loops))
        end
        segs.reject! { |a, b| Geom2D.dist(a, b) <= tol }
        rings(trace(segs, tol), tol)
      end

      # Cyrus-Beck: the part of a-b inside the convex CCW polygon, or nil.
      def clip_to_convex(a, b, poly, tol)
        dx = b[0] - a[0]
        dy = b[1] - a[1]
        t0 = 0.0
        t1 = 1.0
        poly.each_with_index do |p, k|
          q = poly[(k + 1) % poly.size]
          ex = q[0] - p[0]
          ey = q[1] - p[1]
          len = Math.hypot(ex, ey)
          next if len.zero?
          nx = -ey / len # inward normal (left of a CCW edge)
          ny = ex / len
          da = nx * (a[0] - p[0]) + ny * (a[1] - p[1])
          db = nx * (b[0] - p[0]) + ny * (b[1] - p[1])
          # A face edge lying along a cell edge is ambiguous: retry nudged.
          raise Degenerate if da.abs <= tol && db.abs <= tol && overlap?(a, b, p, q, tol)
          den = db - da
          if den.abs < 1e-15
            return nil if da < 0
            next
          end
          t = -da / den
          if den > 0
            t0 = t if t > t0
          elsif t < t1
            t1 = t
          end
          return nil if t0 >= t1
        end
        [[a[0] + dx * t0, a[1] + dy * t0], [a[0] + dx * t1, a[1] + dy * t1]]
      end

      def overlap?(a, b, p, q, tol)
        ex = q[0] - p[0]
        ey = q[1] - p[1]
        l2 = ex * ex + ey * ey
        ta = ((a[0] - p[0]) * ex + (a[1] - p[1]) * ey) / l2
        tb = ((b[0] - p[0]) * ex + (b[1] - p[1]) * ey) / l2
        [ta, tb].max > tol && [ta, tb].min < 1 - tol
      end

      # Parts of the cell edge p-q that are inside the face (holes excluded).
      def inside_parts(p, q, near, loops)
        ts = [0.0, 1.0]
        near.each do |a, b|
          t = Geom2D.segment_cross(p, q, a, b)
          ts << t if t
        end
        ts.sort!
        at = ->(t) { [p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t] }
        out = []
        ts.each_cons(2) do |t0, t1|
          next if t1 - t0 < 1e-12
          next unless Geom2D.inside_face?(at.call((t0 + t1) / 2.0), loops)
          if out.any? && (out.last[2] - t0).abs < 1e-12
            out.last[2] = t1
          else
            out << [nil, t0, t1]
          end
        end
        out.map { |_, t0, t1| [at.call(t0), at.call(t1)] }
      end

      # Chain directed segments end-to-start into closed rings.
      def trace(segs, tol)
        unused = segs.dup
        out = []
        until unused.empty?
          first = unused.shift
          ring = [first[0]]
          cur = first
          loop do
            endp = cur[1]
            break if ring.size >= 2 && Geom2D.dist(endp, first[0]) <= tol
            best = nil
            bd = Float::INFINITY
            unused.each_with_index do |s, i|
              d = Geom2D.dist(s[0], endp)
              if d < bd
                bd = d
                best = i
              end
            end
            if best.nil? || bd > tol
              break if Geom2D.dist(endp, first[0]) <= tol
              raise Degenerate
            end
            cur = unused.delete_at(best)
            ring << cur[0]
          end
          out << ring
        end
        out
      end

      # Counter-clockwise rings are outlines, clockwise ones are holes; each
      # hole goes with the outline that contains it.
      def rings(list, tol)
        min_area = tol * tol
        outers = list.select { |r| Geom2D.signed_area(r) > min_area }
        holes = list.select { |r| Geom2D.signed_area(r) < -min_area }
        pieces = outers.map { |r| { "outer" => r, "holes" => [] } }
        holes.each do |h|
          home = pieces.find { |pc| Geom2D.inside_face?(h[0], [pc["outer"]]) }
          raise Degenerate unless home
          home["holes"] << h
        end
        pieces
      end

      # Give every corner one exact position shared by all pieces that use
      # it (within q), and drop corners that collapse together.
      def weld(pieces, q)
        grid = {}
        canon = lambda do |p|
          kx = (p[0] / q).floor
          ky = (p[1] / q).floor
          (-1..1).each do |dx|
            (-1..1).each do |dy|
              (grid[[kx + dx, ky + dy]] || []).each { |c| return c if Geom2D.dist(c, p) <= q }
            end
          end
          (grid[[kx, ky]] ||= []) << p
          p
        end
        clean = lambda do |ring|
          r = ring.map(&canon).chunk_while { |a, b| a.equal?(b) }.map(&:first)
          r.pop while r.size > 1 && r.last.equal?(r.first)
          r.size >= 3 ? r : nil
        end
        pieces.filter_map do |pc|
          outer = clean.call(pc["outer"])
          next unless outer
          pc.merge("outer" => outer, "holes" => pc["holes"].filter_map { |h| clean.call(h) })
        end
      end
    end
  end
end
