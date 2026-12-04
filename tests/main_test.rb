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
  def shapes(g) g.entities.grep(Sketchup::Face).map { |f| f.outer_loop.vertices.map { |v| v.position.to_a } } end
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
    refute face.deleted?, "original face kept"
    assert_equal "Anti-Tile: Original", face.layer.name, "original face moved to its own tag"
    refute face.layer.visible?, "...which is hidden"
    assert_nil face.material, "original face untouched otherwise (it was unpainted)"
    g = @model.entities.grep(Sketchup::Group).first
    assert_equal face.persistent_id, g.get_attribute(EXT::DICT, "original")
    assert_equal face, PM.original_of(g)
    assert_nil g.layer, "group keeps the face's own tag"
    assert g.entities.to_a.all? { |e| e.layer.name == "Anti-Tile: Patches" }, "patch faces and edges on the Patches tag"
    assert @model.layers["Anti-Tile: Patches"].visible?
    assert_equal "Anti-Tile patches", g.name
    assert_equal "patch", g.get_attribute(EXT::DICT, "type")
    assert_equal "Gravel", g.get_attribute(EXT::DICT, "source")
    stored = JSON.parse(g.get_attribute(EXT::DICT, "settings"))
    assert_equal settings, stored

    faces = g.entities.grep(Sketchup::Face)
    _, pieces = PM.pieces_for(JSON.parse(g.get_attribute(EXT::DICT, "data")), @gravel, settings)
    assert_equal pieces.size, faces.size, "one face per patch"
    assert_equal faces.size, r["patches"]
    assert_equal faces.size, g.get_attribute(EXT::DICT, "patches")
    assert faces.size > 10
    assert_empty g.entities.lines, "no split lines drawn - faces are built directly"
    faces.each do |f|
      assert_equal @gravel, f.material, "front painted (face points up)"
      assert_nil f.back_material
      assert f.positioned[true], "texture positioned"
      f.outer_loop.vertices.each { |v| assert_in_delta 0, v.position.z, 1e-9 }
      assert f.normal.z > 0
    end
    edges = faces.flat_map(&:edges)
    on_side = ->(x, y) { x.abs < 1e-6 || (x - 480).abs < 1e-6 || y.abs < 1e-6 || (y - 360).abs < 1e-6 }
    outline = edges.select { |e| on_side.((e.start_pt.x + e.end_pt.x) / 2, (e.start_pt.y + e.end_pt.y) / 2) }
    refute_empty outline
    assert outline.none?(&:soft), "outline stays visible"
    assert (edges - outline).all? { |e| e.soft && e.smooth }, "patch edges hidden"
    assert_equal true, r["check"], "UVs read back as intended"
    assert_equal [g], @model.selection.to_a
    assert @model.active_view.invalidated
  end

  def test_face_with_hole_keeps_the_hole
    hole = [P.new(100, 100, 0), P.new(100, 160, 0), P.new(200, 160, 0), P.new(200, 100, 0)]
    @model.selection.add(rect(@model.entities, 0, 0, 480, 360, holes: [hole]))
    PM.apply("Gravel", settings)
    g = @model.entities.grep(Sketchup::Group).first
    data = JSON.parse(g.get_attribute(EXT::DICT, "data"))
    assert_equal 2, data["loops"].size
    g.entities.grep(Sketchup::Face).each do |f|
      f.loops.flat_map(&:vertices).each do |v|
        p = v.position
        refute(p.x > 100 + 1e-6 && p.x < 200 - 1e-6 && p.y > 100 + 1e-6 && p.y < 160 - 1e-6, "patch corner inside the hole")
      end
    end
    _, pieces = PM.pieces_for(data, @gravel, settings)
    area = pieces.sum { |pc| EXT::Patches.piece_area(pc) }
    assert_in_delta 480 * 360 - 100 * 60, area, 1e-3, "patches cover the face minus the hole"
  end

  def test_upside_down_unpainted_face_gets_the_back
    f = Sketchup::Face.new([P.new(0, 0, 0), P.new(0, 300, 0), P.new(300, 300, 0), P.new(300, 0, 0)])
    @model.entities.add_face_entity(f)
    f.material = @model.materials["Plain"]
    assert f.normal.z < 0
    @model.selection.add(f)
    PM.apply("Gravel", settings)
    @model.entities.grep(Sketchup::Group).first.entities.grep(Sketchup::Face).each do |nf|
      assert_equal @gravel, nf.back_material
      assert_equal "Plain", nf.material.name, "other side keeps its material"
      assert nf.normal.z < 0, "orientation kept"
    end
  end

  def test_same_seed_same_result
    a = rect(@model.entities, 0, 0, 480, 360)
    @model.selection.add(a)
    PM.apply("Gravel", settings("seed" => 5))
    first = shapes(@model.entities.grep(Sketchup::Group).first)
    Sketchup.reset_model!
    setup
    @model.selection.add(rect(@model.entities, 0, 0, 480, 360))
    PM.apply("Gravel", settings("seed" => 5))
    assert_equal first, shapes(@model.entities.grep(Sketchup::Group).first)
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
    refute ground.deleted?
    assert_equal "original", ground.get_attribute(EXT::DICT, "type")
    assert_nil wall.get_attribute(EXT::DICT, "type")
    # Running it again on the group doesn't patch the hidden original.
    @model.selection.clear
    @model.selection.add(g)
    assert_raises(PM::UserError) { PM.apply("Gravel", settings) }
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

  def test_toggle_between_originals_and_patches
    face = rect(@model.entities, 0, 0, 480, 360)
    face.layer = @model.layers.add("Site")
    @model.selection.add(face)
    PM.apply("Gravel", settings)
    g = @model.entities.grep(Sketchup::Group).first
    assert_equal "Site", g.layer.name, "the Site tag still hides the patches"
    assert_equal :patches, PM.showing
    @model.operations.clear

    r = PM.toggle
    assert_equal({ "showing" => "originals", "recreated" => 0 }, r)
    refute @model.layers["Anti-Tile: Patches"].visible?
    assert @model.layers["Anti-Tile: Original"].visible?
    assert_equal %i[start commit], ops
    assert_equal :originals, PM.showing
    assert_equal "patches", PM.toggle["showing"]
    assert_equal "patches", PM.toggle(:patches)["showing"], "explicit choice"
  end

  def test_remove_restores_the_original
    face = rect(@model.entities, 0, 0, 480, 360)
    face.layer = @model.layers.add("Site")
    @model.selection.add(face)
    PM.apply("Gravel", settings)
    g = @model.entities.grep(Sketchup::Group).first
    r = PM.remove([g])
    assert_equal({ "removed" => 1, "restored" => 1 }, r)
    assert g.deleted?
    assert_equal "Site", face.layer.name, "back on its own tag"
    assert_nil face.get_attribute(EXT::DICT, "type")
    assert_raises(PM::UserError) { PM.remove([face]) }
  end

  def test_old_groups_get_their_original_back
    @model.selection.add(rect(@model.entities, 0, 0, 480, 360))
    PM.apply("Gravel", settings)
    g = @model.entities.grep(Sketchup::Group).first
    old = @model.entities.grep(Sketchup::Face).first
    old.erase! # as 0.1.2 did
    g.delete_attribute(EXT::DICT, "original")
    g.transformation = Geom::Transformation.translation(100, 0, 0) # moved since
    r = PM.toggle
    assert_equal 1, r["recreated"]
    f = PM.original_of(g)
    assert f
    xs = f.outer_loop.vertices.map { |v| v.position.x }
    assert_equal [100.0, 580.0], xs.minmax, "rebuilt where the group is now"
    assert_equal @gravel, f.material
    assert f.normal.z > 0
    assert_equal "Anti-Tile: Original", f.layer.name
    assert_equal 0, PM.toggle["recreated"], "only once"
  end

  # ---------------------------------------------------------------- bake

  BM = EXT::BakeMode
  JPG = ("\xFF\xD8\xFF\xE0".b + Random.new(3).bytes(5000)).freeze

  # Send JPG in 3 chunks the way the panel does, then finish.
  def send_bake(tiles: 8, source: "Gravel", rotate: true)
    BM.start({ "bytes" => JPG.bytesize, "chunks" => 3 })
    JPG.bytes.each_slice((JPG.bytesize / 3.0).ceil).with_index { |part, i| assert_equal i, BM.chunk(i, [part.pack("C*")].pack("m0")) }
    BM.finish({ "source" => source, "bake" => { "tiles" => tiles, "seed" => 4, "outSize" => 8192 },
                "patch" => { "mode" => "random", "patch_size" => nil, "patch_tiles" => 1, "offset" => 100, "rotation" => rotate ? 180 : 0, "scale" => 0, "seed" => 4 } })
  end

  def test_bake_source_info
    @gravel.texture.image_width = 1024
    i = BM.source_info("Gravel")
    assert_equal [TILE, TILE], i["tile"]
    assert_equal [1024, 1024], i["px"]
    assert_equal false, i["baked"]
    assert i["error"] = BM.source_info("Plain")["error"]
  end

  def test_bake_chunks_reassemble_and_must_be_in_order
    BM.start({ "bytes" => 6, "chunks" => 2 })
    BM.chunk(0, ["abc"].pack("m0"))
    assert_raises(PM::UserError) { BM.chunk(0, ["abc"].pack("m0")) }
    BM.chunk(1, ["def"].pack("m0"))
    assert BM.received?
    path = BM.instance_variable_get(:@job)["path"]
    assert_equal "abcdef", File.binread(path)
    BM.cancel
    refute File.exist?(path)
    assert_raises(PM::UserError) { BM.chunk(0, "") }
  end

  def test_bake_makes_material_and_patches_selected_face_in_one_step
    face = rect(@model.entities, 0, 0, 2400, 2400) # 200' square
    face.material = @gravel
    @model.selection.add(face)
    r = send_bake
    assert_equal %i[start commit], ops, "one undo step for material + patches"
    mat = @model.materials["Gravel (Anti-Tile)"]
    assert mat, "new material"
    assert_equal "Gravel (Anti-Tile)", r["material"]
    assert_equal JPG, File.binread(mat.texture.filename), "image arrived intact"
    assert_equal [TILE * 8, TILE * 8], [mat.texture.width, mat.texture.height], "bake size = 8 x texture"
    assert_equal ["bake", "Gravel"], [mat.get_attribute(EXT::DICT, "type"), mat.get_attribute(EXT::DICT, "source")]
    assert_equal 4, JSON.parse(mat.get_attribute(EXT::DICT, "bake"))["seed"]
    assert_equal @gravel.texture.width, TILE, "source material untouched"
    g = @model.entities.grep(Sketchup::Group).first
    assert_equal "Gravel (Anti-Tile)", g.get_attribute(EXT::DICT, "source")
    faces = g.entities.grep(Sketchup::Face)
    assert faces.all? { |f| f.material == mat }, "patches painted with the bake"
    assert_equal r["patches"], faces.size
    assert faces.size.between?(50, 100), "26' 3\" patches on a 200' square: ~58 whole + edge pieces (got #{faces.size})"
    assert_equal @gravel, face.material, "original face keeps its material"
    assert_equal "original", face.get_attribute(EXT::DICT, "type")
    assert_equal mat, @model.materials.current
  end

  def test_bake_in_a_group_finds_faces_by_their_current_material
    d = Sketchup::ComponentDefinition.new("Group")
    ground = rect(d.entities, 0, 0, 1200, 1200)
    ground.material = @gravel
    wall = rect(d.entities, 0, 0, 100, 100, 50)
    wall.material = @model.materials["Plain"]
    g = Sketchup::Group.new(d)
    @model.entities << g
    @model.selection.add(g)
    r = send_bake
    assert r["applied"]
    assert_equal 1, r["faces"]
    assert_nil wall.get_attribute(EXT::DICT, "type")
  end

  def test_bake_on_patch_groups_swaps_their_material
    @model.selection.add(rect(@model.entities, 0, 0, 1200, 1200))
    PM.apply("Gravel", settings)
    g = @model.entities.grep(Sketchup::Group).first
    @model.selection.clear
    @model.selection.add(g)
    @model.operations.clear
    r = send_bake(rotate: false)
    assert_equal %i[start commit], ops
    assert_equal 1, r["groups"]
    assert_equal "Gravel (Anti-Tile)", g.get_attribute(EXT::DICT, "source")
    assert_equal 0, JSON.parse(g.get_attribute(EXT::DICT, "settings"))["rotation"], "rotation off follows the bake setting"
  end

  def test_bake_with_nothing_selected_only_makes_the_material
    r = send_bake
    assert_equal false, r["applied"]
    assert @model.materials["Gravel (Anti-Tile)"]
    assert_empty @model.entities.grep(Sketchup::Group)
    r2 = send_bake(source: "Gravel (Anti-Tile)")
    assert_equal "Gravel (Anti-Tile)2", r2["material"], "unique name; base name without a second suffix"
    assert_equal TILE * 64, @model.materials["Gravel (Anti-Tile)2"].texture.width
  end

  def test_bake_finish_refuses_an_incomplete_transfer
    BM.start({ "bytes" => 10, "chunks" => 2 })
    BM.chunk(0, ["12345"].pack("m0"))
    assert_raises(PM::UserError) { BM.finish({ "source" => "Gravel", "bake" => { "tiles" => 8 } }) }
    assert_empty ops
  end

  def test_bake_selection_info
    f = rect(@model.entities, 0, 0, 240, 120)
    @model.selection.add(f)
    i = BM.selection_info
    assert_equal 1, i["faces"]
    assert_in_delta 240 * 120, i["area"], 1e-6
    assert_in_delta 240, i["extent"], 1e-6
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
    before = shapes(g)
    r = PM.rebuild([g], new_seed: true)
    seed = JSON.parse(g.get_attribute(EXT::DICT, "settings"))["seed"]
    refute_equal 3, seed
    assert_equal seed, r["seed"]
    refute_equal before, shapes(g)
    assert_equal r["patches"], g.entities.grep(Sketchup::Face).size

    PM.rebuild([g], settings: settings("mode" => "mirror", "seed" => 9))
    s = JSON.parse(g.get_attribute(EXT::DICT, "settings"))
    assert_equal ["mirror", 9], s.values_at("mode", "seed")
    assert_equal %i[start commit start commit start commit], ops
  end

  def test_patch_size_is_a_length
    @model.selection.add(rect(@model.entities, 0, 0, 480, 360))
    PM.apply("Gravel", EXT::Settings.patch("patch_size" => 120))
    g = @model.entities.grep(Sketchup::Group).first
    @gravel.texture = Sketchup::Texture.new(240, 240) # texture made bigger in the Materials panel
    _, layout = PM.layout_for(JSON.parse(g.get_attribute(EXT::DICT, "data")), @gravel, JSON.parse(g.get_attribute(EXT::DICT, "settings")))
    assert_in_delta 120, layout.patch_size, 1e-9, "still the size that was typed"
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
