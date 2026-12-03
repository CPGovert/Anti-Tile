# A small stand-in for the SketchUp Ruby API, enough to load an extension's
# main.rb outside SketchUp and exercise its logic. Grow it as your extension
# uses more of the API. Real SketchUp behaviour still has to be checked in
# SketchUp - this catches logic errors, typos and crashes early.
#
#   require_relative "sketchup_stub"
#   load_extension("path/to/src/cg_my_tool/main.rb")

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
