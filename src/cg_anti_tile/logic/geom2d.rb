# Anti-Tile - 2D geometry helpers (pure Ruby, no SketchUp).
# Points are [x, y] arrays. A "face" is a list of loops: loops[0] is the outer
# boundary, the rest are holes (any winding).
module CGTools
  module AntiTile
    module Geom2D
      module_function

      def signed_area(poly)
        s = 0.0
        poly.each_with_index do |a, i|
          b = poly[(i + 1) % poly.size]
          s += a[0] * b[1] - b[0] * a[1]
        end
        s / 2.0
      end

      # Area of a face with holes.
      def face_area(loops)
        loops.each_with_index.sum { |l, i| i.zero? ? signed_area(l).abs : -signed_area(l).abs }
      end

      def perimeter(loops)
        loops.sum { |l| l.each_with_index.sum { |a, i| dist(a, l[(i + 1) % l.size]) } }
      end

      def dist(a, b) Math.hypot(a[0] - b[0], a[1] - b[1]) end

      def bounds(loops)
        pts = loops.flatten(1)
        xs = pts.map(&:first)
        ys = pts.map(&:last)
        [xs.min, ys.min, xs.max, ys.max]
      end

      # Even-odd test across all loops: inside the outer loop and not in a hole.
      def inside_face?(p, loops)
        inside = false
        loops.each do |l|
          j = l.size - 1
          l.each_with_index do |a, i|
            b = l[j]
            if (a[1] > p[1]) != (b[1] > p[1]) &&
               p[0] < (b[0] - a[0]).to_f * (p[1] - a[1]) / (b[1] - a[1]) + a[0]
              inside = !inside
            end
            j = i
          end
        end
        inside
      end

      # Clip a convex polygon to the half-plane n.x <= c. The polygon is a list
      # of [x, y, tag] where tag names the edge that starts at that vertex; the
      # new edge along the clip line gets new_tag. (Sutherland-Hodgman.)
      def clip_half_plane(poly, nx, ny, c, new_tag)
        out = []
        n = poly.size
        n.times do |i|
          a = poly[i]
          b = poly[(i + 1) % n]
          da = nx * a[0] + ny * a[1] - c
          db = nx * b[0] + ny * b[1] - c
          ain = da <= 0
          bin = db <= 0
          if ain
            out << a
            out << lerp_tag(a, b, da / (da - db), new_tag) unless bin
          elsif bin
            out << lerp_tag(a, b, da / (da - db), a[2])
          end
        end
        out
      end

      def lerp_tag(a, b, t, tag)
        [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, tag]
      end

      # Parameter t along a->b where it crosses c->d, or nil.
      def segment_cross(a, b, c, d)
        rx = (b[0] - a[0]).to_f
        ry = (b[1] - a[1]).to_f
        sx = (d[0] - c[0]).to_f
        sy = (d[1] - c[1]).to_f
        den = rx * sy - ry * sx
        return nil if den.abs < 1e-12
        qx = c[0] - a[0]
        qy = c[1] - a[1]
        t = (qx * sy - qy * sx) / den
        u = (qx * ry - qy * rx) / den
        return nil if t <= 0 || t >= 1 || u < -1e-9 || u > 1 + 1e-9
        t
      end

      # The parts of segment a-b inside the face (holes excluded), as [[p, q], ...].
      # Ends that land within `snap` of a boundary vertex are moved onto it and
      # pieces shorter than `min_len` are dropped, so SketchUp never sees
      # sliver edges below its tolerance.
      def clip_segment(a, b, loops, snap: 0.0, min_len: 0.0)
        ts = [0.0, 1.0]
        loops.each do |l|
          l.each_with_index do |c, i|
            t = segment_cross(a, b, c, l[(i + 1) % l.size])
            ts << t if t
          end
        end
        ts = ts.sort.uniq
        at = ->(t) { [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t].map(&:to_f) }
        pieces = []
        ts.each_cons(2) do |t0, t1|
          next if t1 - t0 < 1e-12
          next unless inside_face?(at.call((t0 + t1) / 2.0), loops)
          if pieces.any? && (pieces.last[1] - t0).abs < 1e-12
            pieces.last[1] = t1
          else
            pieces << [t0, t1]
          end
        end
        verts = snap > 0 ? loops.flatten(1) : []
        pieces.filter_map do |t0, t1|
          p = snap_to(at.call(t0), verts, snap)
          q = snap_to(at.call(t1), verts, snap)
          [p, q] if dist(p, q) >= min_len && dist(p, q) > 0
        end
      end

      # Is p within tol of any loop edge?
      def on_boundary?(p, loops, tol)
        loops.any? do |l|
          l.each_with_index.any? do |a, i|
            b = l[(i + 1) % l.size]
            dx = b[0] - a[0]
            dy = b[1] - a[1]
            len2 = dx * dx + dy * dy
            t = len2.zero? ? 0.0 : (((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / len2).clamp(0.0, 1.0)
            Math.hypot(p[0] - a[0] - t * dx, p[1] - a[1] - t * dy) <= tol
          end
        end
      end

      def snap_to(p, verts, tol)
        return p if verts.empty?
        v = verts.min_by { |w| (w[0] - p[0])**2 + (w[1] - p[1])**2 }
        dist(v, p) <= tol ? [v[0], v[1]] : p
      end
    end
  end
end
