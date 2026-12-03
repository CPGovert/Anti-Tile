# Tests for the SketchUp side (main.rb, patch_mode.rb) against the API
# stand-in in sketchup_stub.rb:  ruby tests/main_test.rb
require "minitest/autorun"
require_relative "sketchup_stub"

ROOT = File.expand_path("..", __dir__)
EXT = load_extension(Dir[File.join(ROOT, "src", "*", "main.rb")].first)
PM = EXT::PatchMode
P = Geom::Point3d
TILE = 39.37

class PatchModeTest < Minitest::Test
  def setup
    Sketchup.reset_model!
    UI.messages.clear
    UI.answers.clear
    @model = Sketchup.active_model
    @gravel = @model.materials.add("Gravel", Sketchup::Texture.new(TILE, TILE))
    @model.materials.add("Plain")
    @model.materials.current = @gravel
  end

  def rect(ents, x0, y0, x1, y1, z = 0, holes: [])
    f = Sketchup::Face.new([P.new(x0, y0, z), P.new(x1, y0, z), P.new(x1, y1, z), P.new(x0, y1, z)], holes)
    ents.add_face_entity(f)
  end

  def ops; @model.operations.map(&:first) end
  def settings(over = {}) EXT::Settings.patch({ "patch_tiles" => 2 }.merge(over)) end

  def test_versions_match
    loader = File.read(Dir[File.join(ROOT, "src", "*.rb")].first, encoding: "UTF-8")[/ext\.version\s*=\s*"([^"]+)"/, 1]
    js = File.read(Dir[File.join(ROOT, "src", "*", "ui", "app.js")].first, encoding: "UTF-8")[/const VERSION = "([^"]+)"/, 1]
    assert_equal [EXT::VERSION, EXT::VERSION], [loader, js]
  end

  def test_patch_randomize_a_face
    face = rect(@model.entities, 0, 0, 480, 360)
    @model.selection.add(face)
    r = PM.apply("Gravel", settings)

    assert_equal %i[start commit], ops, "one undo step"
    assert face.deleted?, "original face replaced"
    g = @model.entities.grep(Sketchup::Group).first
    assert_equal "Anti-Tile patches", g.name
    assert_equal "patch", g.get_attribute(EXT::DICT, "type")
    assert_equal "Gravel", g.get_attribute(EXT::DICT, "source")
    stored = JSON.parse(g.get_attribute(EXT::DICT, "settings"))
    assert_equal settings, stored

    f = g.entities.grep(Sketchup::Face).first
    assert_equal @gravel, f.material, "front painted (face points up)"
    assert_nil f.back_material
    frame, layout = PM.layout_for(JSON.parse(g.get_attribute(EXT::DICT, "data")), @gravel, settings)
    assert_equal layout.segments.size, g.entities.lines.size, "every split line drawn"
    g.entities.lines.each { |a, _| assert_in_delta 0, a.z, 1e-9 }
    assert f.positioned[true], "texture positioned"
    split = g.entities.grep(Sketchup::Edge)
    assert split.all?(&:soft) && split.all?(&:smooth), "split lines hidden"
    assert f.edges.none?(&:soft), "outline stays visible"
    assert_equal true, r["check"], "UVs read back as intended"
    assert_equal [g], @model.selection.to_a
    assert @model.active_view.invalidated
    assert frame
  end

  def test_face_with_hole_keeps_the_hole
    hole = [P.new(100, 100, 0), P.new(100, 160, 0), P.new(200, 160, 0), P.new(200, 100, 0)]
    @model.selection.add(rect(@model.entities, 0, 0, 480, 360, holes: [hole]))
    PM.apply("Gravel", settings)
    g = @model.entities.grep(Sketchup::Group).first
    data = JSON.parse(g.get_attribute(EXT::DICT, "data"))
    assert_equal 2, data["loops"].size
    f = g.entities.grep(Sketchup::Face).first
    assert_equal 2, f.loops.size
    _, layout = PM.layout_for(data, @gravel, settings)
    layout.segments.each do |a, b|
      m = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]
      refute(m[0] > 100 && m[0] < 200 && m[1] > 100 && m[1] < 160, "split line inside the hole")
    end
  end

  def test_upside_down_unpainted_face_gets_the_back
    f = Sketchup::Face.new([P.new(0, 0, 0), P.new(0, 300, 0), P.new(300, 300, 0), P.new(300, 0, 0)])
    @model.entities.add_face_entity(f)
    f.material = @model.materials["Plain"]
    assert f.normal.z < 0
    @model.selection.add(f)
    PM.apply("Gravel", settings)
    nf = @model.entities.grep(Sketchup::Group).first.entities.grep(Sketchup::Face).first
    assert_equal @gravel, nf.back_material
    assert_equal "Plain", nf.material.name, "other side keeps its material"
    assert nf.normal.z < 0, "orientation kept"
  end

  def test_same_seed_same_result
    a = rect(@model.entities, 0, 0, 480, 360)
    @model.selection.add(a)
    PM.apply("Gravel", settings("seed" => 5))
    first = @model.entities.grep(Sketchup::Group).first.entities.lines.map { |p, q| [p.to_a, q.to_a] }
    Sketchup.reset_model!
    setup
    @model.selection.add(rect(@model.entities, 0, 0, 480, 360))
    PM.apply("Gravel", settings("seed" => 5))
    assert_equal first, @model.entities.grep(Sketchup::Group).first.entities.lines.map { |p, q| [p.to_a, q.to_a] }
  end

  def test_component_with_copies_is_made_unique_after_asking
    d = Sketchup::ComponentDefinition.new("Site")
    f = rect(d.entities, 0, 0, 480, 360)
    f.material = @gravel
    a = Sketchup::ComponentInstance.new(d)
    b = Sketchup::ComponentInstance.new(d)
    @model.entities << a << b
    @model.selection.add(a)

    UI.answers << IDNO
    assert_nil PM.apply("Gravel", settings)
    assert_empty ops, "said no: nothing touched"
    assert_match(/copies elsewhere/, UI.messages.last)

    PM.apply("Gravel", settings)
    refute_equal a.definition, b.definition
    assert_equal 1, a.definition.entities.grep(Sketchup::Group).size
    assert_empty d.entities.grep(Sketchup::Group), "the other copy is unchanged"
    refute f.deleted?
  end

  def test_group_only_patches_faces_with_the_material
    d = Sketchup::ComponentDefinition.new("Group")
    ground = rect(d.entities, 0, 0, 480, 360)
    ground.material = @gravel
    wall = rect(d.entities, 0, 0, 100, 100, 50)
    wall.material = @model.materials["Plain"]
    g = Sketchup::Group.new(d)
    @model.entities << g
    @model.selection.add(g)
    PM.apply("Gravel", settings)
    assert ground.deleted?
    refute wall.deleted?
  end

  def test_open_group_coordinates_are_converted
    d = Sketchup::ComponentDefinition.new("Open")
    outer = Sketchup::Group.new(d, Geom::Transformation.translation(1000, 0, 0))
    @model.entities << outer
    # Inside an open group the API reports model-axes positions.
    face = rect(d.entities, 1000, 0, 1480, 360)
    @model.active_path = [outer]
    @model.active_entities = d.entities
    @model.edit_transform = outer.transformation
    @model.selection.add(face)
    PM.apply("Gravel", settings)
    g = d.entities.grep(Sketchup::Group).first
    xs = JSON.parse(g.get_attribute(EXT::DICT, "data"))["loops"][0].map(&:first)
    assert_equal [0.0, 480.0], xs.minmax, "stored in the group's own axes"
  end

  def test_errors
    e = assert_raises(PM::UserError) { PM.apply("Gravel", settings) }
    assert_match(/Select the faces/, e.message)
    @model.selection.add(rect(@model.entities, 0, 0, 100, 100))
    e = assert_raises(PM::UserError) { PM.apply("Plain", settings) }
    assert_match(/texture/, e.message)
    assert_empty ops
  end

  def test_many_patches_warns
    @model.selection.add(rect(@model.entities, 0, 0, 20_000, 20_000))
    UI.answers << IDNO
    assert_nil PM.apply("Gravel", settings("patch_tiles" => 1))
    assert_match(/about \d+ patches/, UI.messages.last)
    assert_empty ops
  end

  def test_failure_aborts
    @model.selection.add(rect(@model.entities, 0, 0, 480, 360))
    Sketchup::Face.class_eval { alias_method :_pm, :position_material; def position_material(*) raise "boom" end }
    assert_raises(RuntimeError) { PM.apply("Gravel", settings) }
    assert_equal %i[start abort], ops
  ensure
    Sketchup::Face.class_eval { alias_method :position_material, :_pm }
  end

  def test_rerandomize_and_edit
    @model.selection.add(rect(@model.entities, 0, 0, 480, 360))
    PM.apply("Gravel", settings("seed" => 3))
    g = @model.entities.grep(Sketchup::Group).first
    before = g.entities.lines.dup
    r = PM.rebuild([g], new_seed: true)
    seed = JSON.parse(g.get_attribute(EXT::DICT, "settings"))["seed"]
    refute_equal 3, seed
    assert_equal seed, r["seed"]
    refute_equal before.map { |a, b| [a.to_a, b.to_a] }, g.entities.lines.map { |a, b| [a.to_a, b.to_a] }
    assert_equal 1, g.entities.grep(Sketchup::Face).size

    PM.rebuild([g], settings: settings("mode" => "mirror", "seed" => 9))
    s = JSON.parse(g.get_attribute(EXT::DICT, "settings"))
    assert_equal ["mirror", 9], s.values_at("mode", "seed")
    assert_equal %i[start commit start commit start commit], ops
  end

  def test_settings_remembered
    PM.save_settings(settings("scale" => 12))
    assert_equal 12, PM.saved_settings["scale"]
  end
end

class PanelTest < Minitest::Test
  def setup
    Sketchup.reset_model!
    @model = Sketchup.active_model
    @model.materials.current = @model.materials.add("Gravel", Sketchup::Texture.new(TILE, TILE))
    @dlg = EXT.panel
  end

  def last(fn)
    s = @dlg.scripts.reverse.find { |x| x.start_with?("App.#{fn}(") } or flunk("no App.#{fn} call")
    JSON.parse(s[("App.#{fn}(".size)..-2])
  end

  def test_handshake
    @dlg.fire("ready")
    init = last("init")
    assert_equal EXT::VERSION, init["version"]
    assert_equal "Gravel", init["current"]
    assert_equal ["Gravel"], init["materials"].map { |m| m["name"] }
  end

  def test_preview_sample_and_face
    @dlg.fire("preview", JSON.generate("material" => "Gravel", "settings" => { "patch_tiles" => 2 }))
    pv = last("preview")
    assert_equal "sample", pv["source"]
    assert pv["patches"].size > 5
    f = Sketchup::Face.new([P.new(0, 0, 0), P.new(900, 0, 0), P.new(900, 400, 0), P.new(0, 400, 0)])
    @model.entities.add_face_entity(f)
    @model.selection.add(f)
    @dlg.fire("preview", JSON.generate("material" => "Gravel", "settings" => {}))
    assert_equal "faces", last("preview")["source"]
  end

  def test_length_and_texture
    @dlg.fire("length", "10'")
    assert_equal 120.0, last("length")["inches"]
    @dlg.fire("length", "lots")
    assert last("length")["error"]
    @dlg.fire("texture", "Gravel")
    assert last("texture")["url"].start_with?("data:image/jpeg;base64,")
  end

  def test_apply_errors_reach_the_panel
    @dlg.fire("apply", JSON.generate("material" => "Gravel", "settings" => {}))
    assert_match(/Select the faces/, last("error"))
  end
end
