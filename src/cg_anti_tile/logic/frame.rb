# Anti-Tile - a 2D coordinate frame on a face's plane (pure Ruby).
# 3D points are [x, y, z] arrays in the face's local axes.
module CGTools
  module AntiTile
    class Frame
      attr_reader :origin, :xaxis, :yaxis, :normal

      def self.cross(a, b) [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]] end
      def self.dot(a, b) a[0] * b[0] + a[1] * b[1] + a[2] * b[2] end
      def self.unit(a)
        l = Math.sqrt(dot(a, a))
        raise ArgumentError, "zero-length vector" if l < 1e-12
        a.map { |c| c / l }
      end

      # Newell's method: robust normal of a (possibly concave) polygon.
      def self.newell(pts)
        n = [0.0, 0.0, 0.0]
        pts.each_with_index do |a, i|
          b = pts[(i + 1) % pts.size]
          n[0] += (a[1] - b[1]) * (a[2] + b[2])
          n[1] += (a[2] - b[2]) * (a[0] + b[0])
          n[2] += (a[0] - b[0]) * (a[1] + b[1])
        end
        unit(n)
      end

      # Ground faces get x along the model's red axis; walls get x horizontal.
      def initialize(origin, normal)
        @origin = origin.map(&:to_f)
        @normal = Frame.unit(normal)
        ref = @normal[2].abs > 0.99 ? [1.0, 0.0, 0.0] : Frame.cross([0.0, 0.0, 1.0], @normal)
        d = Frame.dot(ref, @normal)
        @xaxis = Frame.unit([ref[0] - d * @normal[0], ref[1] - d * @normal[1], ref[2] - d * @normal[2]])
        @yaxis = Frame.cross(@normal, @xaxis)
      end

      def to2d(p)
        v = [p[0] - @origin[0], p[1] - @origin[1], p[2] - @origin[2]]
        [Frame.dot(v, @xaxis), Frame.dot(v, @yaxis)]
      end

      def to3d(q)
        (0..2).map { |k| @origin[k] + q[0] * @xaxis[k] + q[1] * @yaxis[k] }
      end
    end
  end
end
