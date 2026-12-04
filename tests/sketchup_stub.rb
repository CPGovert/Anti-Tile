# A small stand-in for the SketchUp Ruby API, enough to load an extension's
# main.rb outside SketchUp and exercise its logic. Grow it as your extension
# uses more of the API. Real SketchUp behaviour still has to be checked in
# SketchUp - this catches logic errors, typos and crashes early.
#
#   require_relative "sketchup_stub"
#   load_extension("path/to/src/cg_anti_tile/main.rb")

require "json"

class Numeric
  def mm; self / 25.4; end
  def cm; self / 2.54; end
  def m; self / 0.0254; end
  def inch; self; end
  def feet; self * 12.0; end
end

$loaded_files = []
def file_loaded?(f) $loaded_files.include?(f) end
def file_loaded(f) $loaded_files << f end

module Geom
  class Point3d
    attr_reader :x, :y, :z
    def initialize(x = 0, y = 0, z = 0) @x, @y, @z = x.to_f, y.to_f, z.to_f end
    def transform(t) t.apply(self) end
    def to_a; [x, y, z] end
    def inspect; "Point3d(#{x.round(3)}, #{y.round(3)}, #{z.round(3)})" end
  end

  class Vector3d < Point3d
    def length; Math.sqrt(x * x + y * y + z * z) end
  end

  # 3x4 affine matrix [[a,b,c,tx],[d,e,f,ty],[g,h,i,tz]]
  class Transformation
    attr_reader :m
    def initialize(m = [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0]]) @m = m end
    def self.translation(x, y = nil, z = nil)
      x, y, z = x.to_a if y.nil?
      new([[1, 0, 0, x], [0, 1, 0, y], [0, 0, 1, z]])
    end
    # rotation about the Z axis through the origin (degrees, for tests)
    def self.rotz(deg)
      r = deg * Math::PI / 180; c = Math.cos(r); s = Math.sin(r)
      new([[c, -s, 0, 0], [s, c, 0, 0], [0, 0, 1, 0]])
    end
    def self.scaling(s) new([[s, 0, 0, 0], [0, s, 0, 0], [0, 0, s, 0]]) end
    def origin; Point3d.new(@m[0][3], @m[1][3], @m[2][3]) end
    def apply(p) Point3d.new(*@m.map { |r| r[0] * p.x + r[1] * p.y + r[2] * p.z + r[3] }) end
    def *(o)
      return apply(o) if o.is_a?(Point3d)
      a = @m; b = o.m
      Transformation.new((0..2).map { |i| (0..3).map { |j| (0..2).sum { |k| a[i][k] * b[k][j] } + (j == 3 ? a[i][3] : 0) } })
    end
    def inverse
      a = @m
      det = a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
      inv = [
        [(a[1][1] * a[2][2] - a[1][2] * a[2][1]), -(a[0][1] * a[2][2] - a[0][2] * a[2][1]), (a[0][1] * a[1][2] - a[0][2] * a[1][1])],
        [-(a[1][0] * a[2][2] - a[1][2] * a[2][0]), (a[0][0] * a[2][2] - a[0][2] * a[2][0]), -(a[0][0] * a[1][2] - a[0][2] * a[1][0])],
        [(a[1][0] * a[2][1] - a[1][1] * a[2][0]), -(a[0][0] * a[2][1] - a[0][1] * a[2][0]), (a[0][0] * a[1][1] - a[0][1] * a[1][0])],
      ].map { |r| r.map { |v| v / det } }
      t = (0..2).map { |i| -(0..2).sum { |k| inv[i][k] * a[k][3] } }
      Transformation.new((0..2).map { |i| inv[i] + [t[i]] })
    end
  end

  class BoundingBox
    attr_reader :min, :max
    def initialize(min = Point3d.new, max = Point3d.new) @min, @max = min, max end
    def corner(i)
      Point3d.new(i & 1 == 0 ? @min.x : @max.x, i & 2 == 0 ? @min.y : @max.y, i & 4 == 0 ? @min.z : @max.z)
    end
    def width; @max.x - @min.x end
    def height; @max.y - @min.y end
    def depth; @max.z - @min.z end
  end
end

module Sketchup
  module Attributes
    def attrs; @attrs ||= Hash.new { |h, k| h[k] = {} } end
    def set_attribute(dict, key, value) attrs[dict][key] = value end
    def get_attribute(dict, key, default = nil) attrs[dict].fetch(key, default) end
    def delete_attribute(dict, key = nil) key ? attrs[dict].delete(key) : attrs.delete(dict) end
  end

  class Entity
    include Attributes
    def valid?; true end
  end

  class ComponentDefinition < Entity
    attr_accessor :name, :bounds
    def initialize(name = "Definition", bounds = Geom::BoundingBox.new) @name, @bounds = name, bounds end
    def entities; @entities ||= Entities.new end
  end

  class Drawingelement < Entity
    attr_accessor :name, :transformation, :definition, :layer, :material, :hidden
    def initialize(definition, transformation = Geom::Transformation.new, name = "")
      @definition, @transformation, @name = definition, transformation, name
    end
    def bounds
      pts = (0..7).map { |c| @definition.bounds.corner(c).transform(@transformation) }
      Geom::BoundingBox.new(Geom::Point3d.new(pts.map(&:x).min, pts.map(&:y).min, pts.map(&:z).min),
                            Geom::Point3d.new(pts.map(&:x).max, pts.map(&:y).max, pts.map(&:z).max))
    end
  end
  class Group < Drawingelement
    def entities; definition.entities end
  end
  class ComponentInstance < Drawingelement; end

  class Entities < Array
    def add_instance(defn, t) i = ComponentInstance.new(defn, t); self << i; i end
  end

  class Selection < Array
    def add(*a) a.flatten.each { |e| self << e unless include?(e) } end
    def remove(*a) a.flatten.each { |e| delete(e) } end
    def add_observer(o) (@observers ||= []) << o; true end
  end

  class Model
    include Attributes
    attr_accessor :edit_transform, :title
    attr_reader :operations
    def initialize
      @edit_transform = Geom::Transformation.new
      @operations = []
      @title = "Test model"
    end
    def selection; @selection ||= Selection.new end
    def entities; @entities ||= Entities.new end
    def active_entities; entities end
    def definitions; @definitions ||= [] end
    def start_operation(name, *_) @operations << [:start, name] end
    def commit_operation; @operations << [:commit] end
    def abort_operation; @operations << [:abort] end
  end

  class SelectionObserver; end
  class AppObserver; end
  class ModelObserver; end

  class << self
    attr_accessor :status_text
    def active_model; @model ||= Model.new end
    def reset_model!; @model = Model.new end
    def platform; :platform_win end
    def version; "26.0.0" end
    def add_observer(o) (@observers ||= []) << o; true end
  end
end

TB_NEVER_SHOWN = -1
MF_ENABLED = 0
MF_GRAYED = 1

module UI
  @messages = []
  class << self
    attr_reader :messages
    def messagebox(msg, *_) @messages << msg; 1 end
    def menu(_name = "Extensions") Menu.new end
    def add_context_menu_handler(&blk) (@context ||= []) << blk end
    def context_handlers; @context || [] end
    def openpanel(*) nil end
    def savepanel(*) nil end
    def select_directory(*) nil end
    def start_timer(*) 1 end
    def stop_timer(*) end
  end

  class Menu
    def add_item(*_a, &_b) self end
    def add_submenu(_n) Menu.new end
    def add_separator; end
  end

  class Command
    attr_accessor :small_icon, :large_icon, :tooltip, :status_bar_text, :menu_text
    def initialize(name, &blk) @name, @blk = name, blk end
    def set_validation_proc(&b) @validate = b end
    def run; @blk.call end
  end

  class Toolbar
    def initialize(name) @name, @items = name, [] end
    def add_item(c) @items << c end
    def add_separator; end
    def get_last_state; TB_NEVER_SHOWN end
    def show; end
    def restore; end
  end

  # Records what the extension does with its dialog; call `fire` to simulate
  # the page calling sketchup.name(...).
  class HtmlDialog
    STYLE_DIALOG = 0
    STYLE_UTILITY = 1
    STYLE_WINDOW = 2
    attr_reader :scripts, :callbacks, :file
    def initialize(*_o) @scripts = []; @callbacks = {}; @visible = false end
    def set_file(f) @file = f end
    def set_html(h) @html = h end
    def add_action_callback(n, &b) @callbacks[n] = b end
    def execute_script(s) @scripts << s end
    def fire(name, *args) @callbacks.fetch(name).call(nil, *args) end
    def show; @visible = true end
    def close; @visible = false end
    def visible?; @visible end
    def bring_to_front; end
    def set_size(*) end
    def set_position(*) end
  end
end


# ----------------------------------------------------------------------------
# Faces, edges, materials - enough for Anti-Tile's patch mode. Faces are
# stored as loops of points; add_line records lines but does NOT split faces
# (splitting is SketchUp's job and has to be checked in SketchUp).

require "tmpdir"

MB_OK = 0
MB_YESNO = 4
IDOK = 1
IDYES = 6
IDNO = 7

class String
  # "120", "10'", "36\"", "2m", "500mm" -> inches (a Float stands in for Length)
  def to_l
    t = strip
    v = Float(t[/\A-?[\d.]+/] || raise(ArgumentError, "bad length"))
    case t
    when /mm\z/ then v / 25.4
    when /cm\z/ then v / 2.54
    when /m\z/ then v / 0.0254
    when /'\z/ then v * 12
    else v
    end
  end
end

module Geom
  class Vector3d
    def transform(t) Vector3d.new(*t.m.map { |r| r[0] * x + r[1] * y + r[2] * z }) end
    def reverse; Vector3d.new(-x, -y, -z) end
  end

  class PolygonMesh
    def initialize(tris) @tris = tris end
    def count_polygons; @tris.size end
    def polygon_points_at(i) @tris[i - 1] end
  end
end

module UI
  @answers = []
  class << self
    attr_reader :answers
    # Queue answers with UI.answers << IDNO; default is "Yes"/"OK".
    def messagebox(msg, type = MB_OK, *_)
      @messages << msg
      a = @answers.shift
      a || (type == MB_YESNO ? IDYES : IDOK)
    end
  end
end

module Sketchup
  class MaterialsObserver; end

  class Entity
    attr_accessor :parent_entities
    def erase!
      @erased = true
      parent_entities&.delete(self)
      true
    end
    def valid?; !@erased end
    def deleted?; !!@erased end
    def model; Sketchup.active_model end
  end

  class Texture
    attr_reader :width, :height, :filename
    def initialize(w, h, filename = "gravel.jpg") @width, @height, @filename = w, h, filename end
    def valid?; true end
    def write(path, _colorize = false) File.binwrite(path, "\xFF\xD8\xFF\xE0fakejpeg".b); true end
  end

  class Material < Entity
    attr_accessor :name, :texture
    def initialize(name, texture = nil) @name, @texture = name, texture end
    def display_name; @name end
  end

  class Materials
    include Enumerable
    attr_accessor :current
    def initialize; @list = [] end
    def add(name, texture = nil) m = Material.new(name, texture); @list << m; m end
    def [](name) name.is_a?(Integer) ? @list[name] : @list.find { |m| m.name == name } end
    def each(&b) @list.each(&b) end
    def to_a; @list.dup end
    def size; @list.size end
    def add_observer(o) (@observers ||= []) << o; true end
  end

  class Vertex < Entity
    attr_reader :position
    def initialize(p) @position = p end
  end

  class Loop < Entity
    attr_reader :vertices
    def initialize(pts, outer) @vertices = pts.map { |p| Vertex.new(p) }; @outer = outer end
    def outer?; @outer end
  end

  class Edge < Entity
    attr_accessor :soft, :smooth, :hidden
    attr_reader :start_pt, :end_pt
    def initialize(a, b, faces = []) @start_pt, @end_pt, @faces = a, b, faces end
    def start; Vertex.new(@start_pt) end
    def end; Vertex.new(@end_pt) end
    def faces; @faces.reject(&:deleted?) end
    def add_face(f) @faces << f end
  end

  # Records the UV mapping position_material was given and answers UVHelper
  # queries from it, so tests can check that the point pairs are consistent.
  class UVHelper
    def initialize(front, back) @front, @back = front, back end
    def get_front_UVQ(p) UVHelper.solve(@front, p) end
    def get_back_UVQ(p) UVHelper.solve(@back, p) end

    def self.solve(pts, p)
      raise "no mapping" unless pts
      m0, uv0, m1, uv1, m2, uv2 = pts
      e1 = [m1.x - m0.x, m1.y - m0.y, m1.z - m0.z]
      e2 = [m2.x - m0.x, m2.y - m0.y, m2.z - m0.z]
      d = [p.x - m0.x, p.y - m0.y, p.z - m0.z]
      dot = ->(a, b) { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
      a11 = dot.(e1, e1); a12 = dot.(e1, e2); a22 = dot.(e2, e2)
      b1 = dot.(d, e1); b2 = dot.(d, e2)
      det = a11 * a22 - a12 * a12
      al = (b1 * a22 - b2 * a12) / det
      be = (a11 * b2 - a12 * b1) / det
      Geom::Point3d.new(uv0.x + al * (uv1.x - uv0.x) + be * (uv2.x - uv0.x),
                        uv0.y + al * (uv1.y - uv0.y) + be * (uv2.y - uv0.y), 1.0)
    end
  end

  class Face < Entity
    attr_accessor :material, :back_material, :layer
    attr_reader :loops, :positioned, :edges
    def initialize(outer, holes = [])
      @loops = [Loop.new(outer, true)] + holes.map { |h| Loop.new(h, false) }
      @positioned = {}
      @edges = @loops.flat_map { |l| v = l.vertices.map(&:position); v.each_with_index.map { |a, i| Edge.new(a, v[(i + 1) % v.size], [self]) } }
    end
    def outer_loop; @loops.first end
    def vertices; @loops.flat_map(&:vertices) end
    def parent; parent_entities.owner end
    def normal
      pts = outer_loop.vertices.map(&:position)
      n = [0.0, 0.0, 0.0]
      pts.each_with_index do |a, i|
        b = pts[(i + 1) % pts.size]
        n[0] += (a.y - b.y) * (a.z + b.z); n[1] += (a.z - b.z) * (a.x + b.x); n[2] += (a.x - b.x) * (a.y + b.y)
      end
      l = Math.sqrt(n.sum { |c| c * c })
      Geom::Vector3d.new(*n.map { |c| c / l })
    end
    def reverse!
      @loops = @loops.map { |l| Loop.new(l.vertices.map(&:position).reverse, l.outer?) }
      @reversed = !@reversed
      self
    end
    def position_material(mat, pts, front)
      raise ArgumentError, "points must be 2, 4, 6 or 8" unless [2, 4, 6, 8].include?(pts.size)
      Sketchup.active_model.positions << [self, mat, front]
      @positioned[front] = pts
      self
    end
    def get_UVHelper(_f = true, _b = true, *_) UVHelper.new(@positioned[true], @positioned[false]) end
    def mesh(_flags = 0)
      v = outer_loop.vertices.map(&:position)
      Geom::PolygonMesh.new((1...v.size - 1).map { |i| [v[0], v[i], v[i + 1]] })
    end
    def area; 0.0 end
  end

  class EntitiesBuilder
    def initialize(ents) @ents = ents end
    def add_face(outer, holes: []) @ents.add_face_entity(Face.new(outer, holes)) end
  end

  class Entities
    attr_accessor :owner
    def lines; @lines ||= [] end
    def add_face_entity(f) f.parent_entities = self; self << f; f end
    def add_face(*pts) add_face_entity(Face.new(pts.flatten)) end
    def build; yield EntitiesBuilder.new(self); end
    def add_line(a, b) e = Edge.new(a, b); e.parent_entities = self; self << e; lines << [a, b]; e end
    def add_group(*_)
      d = ComponentDefinition.new("Group")
      g = Group.new(d)
      g.parent_entities = self
      self << g
      g
    end
    def clear!; each { |e| e.instance_variable_set(:@erased, true) }; clear; lines.clear; true end
    # Edges stand in for the faces' own edges too.
    def to_a; super + grep(Face).flat_map(&:edges) end
  end

  class ComponentDefinition
    def entities; @entities ||= Entities.new.tap { |e| e.owner = self } end
    def instances; @instances ||= [] end
  end

  class Drawingelement
    alias_method :_init_de, :initialize
    def initialize(*a)
      _init_de(*a)
      definition.instances << self if definition.respond_to?(:instances)
    end
    def make_unique
      return self if definition.instances.size < 2
      old = definition
      old.instances.delete(self)
      @definition = ComponentDefinition.new(old.name + "#1", old.bounds)
      @definition.instances << self
      old.entities.each do |e|
        next unless e.is_a?(Face)
        f = Face.new(e.outer_loop.vertices.map(&:position), e.loops[1..].map { |l| l.vertices.map(&:position) })
        f.material = e.material
        f.back_material = e.back_material
        @definition.entities.add_face_entity(f)
      end
      self
    end
  end

  class Layer < Entity
    attr_accessor :name, :visible
    def initialize(name) @name, @visible = name, true end
    def visible?; @visible end
  end

  class Layers
    include Enumerable
    def initialize; @list = [Layer.new("Layer0")] end
    def add(name) self[name] || (@list << Layer.new(name)).last end
    def [](k) k.is_a?(Integer) ? @list[k] : @list.find { |l| l.name == k } end
    def each(&b) @list.each(&b) end
  end

  class Entity
    def persistent_id; @persistent_id ||= (Entity.next_pid += 1) end
    class << self; attr_accessor :next_pid end
    self.next_pid = 1000
  end

  class Edge
    attr_accessor :layer
  end

  class Drawingelement
    def parent; parent_entities.owner end
  end

  # Materials made from an image file (Bake): Material#texture= takes a path
  # or [path, width, height]; Materials#add makes names unique like SketchUp.
  class Texture
    attr_writer :image_width, :image_height
    def image_width; @image_width || 1024 end
    def image_height; @image_height || 1024 end
    def size=(v) @width, @height = v.is_a?(Array) ? v : [v, v] end
  end

  class Material
    def texture=(v)
      return @texture = v if v.is_a?(Texture)
      path, w, h = v.is_a?(Array) ? v : [v]
      return @texture = nil if path.nil?
      raise ArgumentError, "no such file #{path}" unless File.exist?(path)
      @texture = Texture.new(w || 39, h || w || 39, path)
    end
  end

  class Materials
    alias_method :_add, :add
    def add(name = "Material", texture = nil)
      base, n, unique = name, 1, name
      unique = "#{base}#{n += 1}" while self[unique]
      _add(unique, texture)
    end
  end

  class Face
    # Planar area (outer loop minus holes), in square inches.
    def area
      ring = lambda do |pts|
        n = [0.0, 0.0, 0.0]
        pts.each_with_index do |a, i|
          b = pts[(i + 1) % pts.size]
          n[0] += a.y * b.z - a.z * b.y; n[1] += a.z * b.x - a.x * b.z; n[2] += a.x * b.y - a.y * b.x
        end
        Math.sqrt(n.sum { |c| c * c }) / 2
      end
      ls = loops.map { |l| l.vertices.map(&:position) }
      ring.call(ls[0]) - ls[1..].sum { |l| ring.call(l) }
    end
    def bounds
      pts = vertices.map(&:position)
      Geom::BoundingBox.new(Geom::Point3d.new(pts.map(&:x).min, pts.map(&:y).min, pts.map(&:z).min),
                            Geom::Point3d.new(pts.map(&:x).max, pts.map(&:y).max, pts.map(&:z).max))
    end
  end

  class View
    attr_reader :invalidated
    def invalidate; @invalidated = true; self end
  end

  class Model
    attr_writer :active_entities
    attr_accessor :active_path
    def materials; @materials ||= Materials.new end
    def entities; @entities ||= Entities.new.tap { |e| e.owner = self } end
    def active_entities; @active_entities || entities end
    def active_view; @view ||= View.new end
    def positions; @positions ||= [] end
    def layers; @layers ||= Layers.new end
    # Walks the model like SketchUp's lookup does (faces and groups at any depth).
    def find_entity_by_persistent_id(pid)
      walk = lambda do |ents|
        ents.each do |e|
          return e if e.persistent_id == pid
          r = walk.call(e.definition.entities) if e.is_a?(Drawingelement) && e.definition
          return r if r
        end
        nil
      end
      walk.call(entities)
    end
  end

  @defaults = {}
  class << self
    attr_reader :defaults
    def write_default(section, key, value) @defaults[[section, key]] = value; true end
    def read_default(section, key, default = nil) @defaults.fetch([section, key], default) end
    def format_length(x) "#{x.to_f.round(2)}\"" end
    def temp_dir; Dir.tmpdir end
  end
end

# Load an extension's main.rb (the loader's constants are defined here, like
# SketchUp would after the loader ran).
def load_extension(main_rb, module_path: nil)
  src = File.read(main_rb, encoding: "UTF-8")
  plugin_dir = File.dirname(main_rb)
  plugin_id = File.basename(plugin_dir)
  mod = module_path || src[/module CGTools\s+module (\w+)/m, 1]
  eval("module CGTools; module #{mod}; PLUGIN_ID = #{plugin_id.inspect} unless const_defined?(:PLUGIN_ID); " \
       "PLUGIN_DIR = #{plugin_dir.inspect} unless const_defined?(:PLUGIN_DIR); end; end")
  eval(src.sub("require 'sketchup.rb'", ""), TOPLEVEL_BINDING, main_rb)
  CGTools.const_get(mod)
end
