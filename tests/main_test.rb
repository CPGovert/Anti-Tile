# Tests for main.rb using the SketchUp API stand-in.
#   ruby tests/main_test.rb            (from the repo root; exits 1 on failure)
require_relative "sketchup_stub"

ROOT = File.expand_path("..", __dir__)
main = Dir[File.join(ROOT, "src", "*", "main.rb")].first or abort("no src/<plugin>/main.rb")
EXT = load_extension(main)

$fails = 0
def check(label, ok, detail = "")
  $fails += 1 unless ok
  puts "#{ok ? 'ok  ' : 'FAIL'} #{label}#{ok || detail.empty? ? '' : "  (#{detail})"}"
end

T = Geom::Transformation
P = Geom::Point3d
model = Sketchup.active_model

# Three boxes, the middle one rotated 180 degrees so its origin sits at the
# far end - sorting must use geometry, not origins.
box = Sketchup::ComponentDefinition.new("Box", Geom::BoundingBox.new(P.new(0, 0, 0), P.new(10, 10, 10)))
a = Sketchup::ComponentInstance.new(box, T.translation(0, 0, 0))
b = Sketchup::ComponentInstance.new(box, T.translation(40, 0, 0) * T.rotz(180)) # spans x 30..40
c = Sketchup::Group.new(box, T.translation(60, 0, 0))
model.selection.add(c, b, a)

n = EXT.number_selection
check("numbers the selection", n == 3, n.inspect)
check("left to right by geometry", [a, b, c].map(&:name) == %w[0001 0002 0003], [a, b, c].map(&:name).inspect)
check("one undo step", model.operations.count { |o| o[0] == :start } == 1, model.operations.inspect)
check("stores an attribute", b.get_attribute(EXT::DICT, "index") == 2)

model.selection.clear
model.selection.add(a)
check("warns with one object", EXT.number_selection.nil? && UI.messages.last.to_s.start_with?("Select two"))

# Panel callbacks: the page calls sketchup.ready -> Ruby answers App.init(...)
dlg = EXT.panel
dlg.fire("ready")
init = dlg.scripts.last.to_s
check("panel handshake sends the version", init.start_with?("App.init(") && init.include?(EXT::VERSION), init)

# Versions must match in all three places
loader = File.read(Dir[File.join(ROOT, "src", "*.rb")].first)[/ext\.version\s*=\s*"([^"]+)"/, 1]
js = File.read(Dir[File.join(ROOT, "src", "*", "ui", "app.js")].first)[/const VERSION = "([^"]+)"/, 1]
check("versions match (loader #{loader}, main.rb #{EXT::VERSION}, app.js #{js})", loader == EXT::VERSION && js == EXT::VERSION)

exit($fails.zero? ? 0 : 1)
