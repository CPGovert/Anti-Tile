# Pure-logic tests (no SketchUp): ruby tests/logic_test.rb
require "minitest/autorun"
LOGIC = File.expand_path("../src/cg_anti_tile/logic", __dir__)
%w[rng geom2d frame settings layout patches].each { |f| require File.join(LOGIC, f) }

AT = CGTools::AntiTile

module Fixtures
  # 40' x 30' slab (inches) with a 6' x 4' hole, origin away from 0,0.
  SLAB = [[[100, 200], [580, 200], [580, 560], [100, 560]],
          [[300, 300], [300, 348], [372, 348], [372, 300]]].freeze
  # L-shaped (concave) face.
  ELL = [[[0, 0], [400, 0], [400, 150], [150, 150], [150, 400], [0, 400]]].freeze
  TILE = 39.37 # 1 m texture

  def settings(over = {}) AT::Settings.patch(over) end
  def random_layout(over = {}, loops = SLAB) AT::Layout.build(loops, TILE, TILE, settings({ "patch_tiles" => 2.5 }.merge(over))) end
  def cut(over = {}, loops = SLAB) AT::Patches.build(loops, TILE, TILE, settings({ "patch_tiles" => 2.5 }.merge(over))) end

  def piece_loops(pc) [pc["outer"]] + pc["holes"] end

  # Every point of the face is in exactly one piece; points outside or in a
  # hole are in none.
  def assert_covers_exactly(pieces, loops, n = 400)
    xmin, ymin, xmax, ymax = AT::Geom2D.bounds(loops)
    n.times do |k|
      p = [xmin + (xmax - xmin) * AT::Rng.float(77, k, 0), ymin + (ymax - ymin) * AT::Rng.float(77, k, 1)]
      want = AT::Geom2D.inside_face?(p, loops) ? 1 : 0
      got = pieces.count { |pc| AT::Geom2D.inside_face?(p, piece_loops(pc)) }
      assert_equal want, got, "point #{p.map { |c| c.round(2) }}"
    end
    area = pieces.sum { |pc| AT::Patches.piece_area(pc) }
    assert_in_delta AT::Geom2D.face_area(loops), area, 1e-3
  end

  # Inside edges are shared by exactly two pieces (opposite directions, same
  # welded corners) - what lets SketchUp join them into one soft edge.
  def assert_shared_edges(pieces, loops)
    dir = Hash.new(0)
    pieces.each { |pc| piece_loops(pc).each { |r| r.each_with_index { |a, i| dir[[a, r[(i + 1) % r.size]]] += 1 } } }
    dir.each do |(a, b), count|
      assert_equal 1, count, "edge used twice in the same direction"
      next if dir.key?([b, a])
      m = [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]
      assert AT::Geom2D.on_boundary?(m, loops, 1e-6), "unshared edge #{a.inspect}-#{b.inspect} not on the outline"
    end
  end
end

class RngTest < Minitest::Test
  def test_deterministic_and_order_free
    assert_equal AT::Rng.hash(42, 3, -7, 2), AT::Rng.hash(42, 3, -7, 2)
    refute_equal AT::Rng.hash(42, 3, -7, 2), AT::Rng.hash(43, 3, -7, 2)
    refute_equal AT::Rng.hash(42, 3, -7, 2), AT::Rng.hash(42, -7, 3, 2)
  end

  # Fixed values: the JavaScript port (Phase 2) must give exactly these.
  def test_reference_vectors
    assert_equal [3760792759, 36053939, 2942633689], [AT::Rng.hash(0), AT::Rng.hash(1, 2, 3, 4), AT::Rng.hash(123_456, -1, -2, 7)]
    v = (0...2000).map { |i| AT::Rng.float(9, i) }
    assert v.all? { |x| x >= 0 && x < 1 }
    assert_in_delta 0.5, v.sum / v.size, 0.03
  end

  def test_int_range
    v = (0...1000).map { |i| AT::Rng.int(5, 2, 4, i) }
    assert_equal [2, 3, 4], v.uniq.sort
  end
end

class Geom2DTest < Minitest::Test
  include Fixtures
  G = AT::Geom2D

  def test_area_with_hole
    assert_in_delta 480 * 360 - 72 * 48, G.face_area(SLAB), 1e-6
  end

  def test_inside_respects_holes
    assert G.inside_face?([150, 250], SLAB)
    refute G.inside_face?([330, 320], SLAB), "inside the hole"
    refute G.inside_face?([50, 250], SLAB)
    refute G.inside_face?([300, 300], ELL)
  end

  def test_clip_segment_through_hole
    pieces = G.clip_segment([0, 324], [700, 324], SLAB)
    assert_equal 2, pieces.size
    assert_in_delta 100, pieces[0][0][0], 1e-9
    assert_in_delta 300, pieces[0][1][0], 1e-9
    assert_in_delta 372, pieces[1][0][0], 1e-9
    assert_in_delta 580, pieces[1][1][0], 1e-9
  end

  def test_clip_segment_concave_gives_two_pieces
    assert_equal 2, G.clip_segment([300, 100], [100, 300], ELL).size, "dips out through the notch"
    assert_equal 1, G.clip_segment([300, -10], [300, 500], ELL).size
  end

  def test_on_boundary
    assert G.on_boundary?([340, 300.005], SLAB, 0.01), "on the hole's edge"
    refute G.on_boundary?([340, 310], SLAB, 0.01)
  end

  def test_snap_and_min_len
    p = G.clip_segment([100.02, 100], [100.02, 300], [[[0, 0], [100, 0], [100, 200], [0, 200]], [[200, 0], [300, 0], [300, 50]]].take(1), snap: 0.05, min_len: 0.05)
    assert_empty p # outside the face
    q = G.clip_segment([50, 199.97], [50, 300], [[[0, 0], [100, 0], [100, 200], [0, 200]]], snap: 0.05, min_len: 0.05)
    assert_empty q, "a 0.03\" sliver is dropped"
    r = G.clip_segment([99.97, -10], [99.97, 100], [[[0, 0], [100, 0], [100, 200], [0, 200]]], snap: 0.05, min_len: 0.05)
    assert_equal [100, 0], r[0][0], "end snapped onto the corner"
  end
end

class FrameTest < Minitest::Test
  def test_ground_and_wall_frames_round_trip
    [[0, 0, 1], [0, 0, -1], [1, 0, 0], [0.3, -0.5, 0.8]].each do |n|
      f = AT::Frame.new([10, 20, 30], n)
      assert_in_delta 0, AT::Frame.dot(f.xaxis, f.normal), 1e-9
      assert_in_delta 0, AT::Frame.dot(f.xaxis, f.yaxis), 1e-9
      p = f.to3d([12.5, -4])
      assert_in_delta 12.5, f.to2d(p)[0], 1e-9
      assert_in_delta(-4, f.to2d(p)[1], 1e-9)
    end
    assert_equal [1.0, 0.0, 0.0], AT::Frame.new([0, 0, 0], [0, 0, 1]).xaxis
  end

  def test_newell_concave
    n = AT::Frame.newell([[0, 0, 0], [4, 0, 0], [4, 1, 0], [1, 1, 0], [1, 4, 0], [0, 4, 0]])
    assert_in_delta 1, n[2], 1e-9
  end
end

class SettingsTest < Minitest::Test
  def test_clamps_and_defaults
    s = AT::Settings.patch("scale" => 40, "rotation" => -5, "mode" => "bogus", "seed" => "77", "junk" => 1)
    assert_equal 15, s["scale"]
    assert_equal 0, s["rotation"]
    assert_equal "random", s["mode"]
    assert_equal 77, s["seed"]
    refute s.key?("junk")
    assert_nil s["patch_size"], "automatic by default"
    assert_equal 1.0, s["patch_tiles"], "default patch = one texture repeat"
  end

  def test_typed_patch_size_survives_a_texture_resize
    s = AT::Settings.patch("patch_size" => 72)
    assert_equal 3.0, AT::Settings.resolve(s, 24, 24)["patch_tiles"]
    assert_equal 0.5, AT::Settings.resolve(s, 144, 144)["patch_tiles"]
    assert_equal 1.0, AT::Settings.resolve(AT::Settings.patch({}), 144, 144)["patch_tiles"], "auto follows the texture"
    assert_nil AT::Settings.patch("patch_size" => -3)["patch_size"]
    assert_equal AT::Settings::PATCH_DEFAULTS.keys.sort, AT::Settings.patch(nil).keys.sort
  end
end

class RandomLayoutTest < Minitest::Test
  include Fixtures

  def test_same_seed_same_result
    assert_equal cut[1], cut[1]
    refute_equal cut[1], cut("seed" => 2)[1]
  end

  def test_pieces_cover_the_face_exactly
    [SLAB, ELL].each do |loops|
      [1, 2, 3].each do |seed|
        _, pieces = cut({ "seed" => seed }, loops)
        assert_covers_exactly(pieces, loops)
        assert_shared_edges(pieces, loops)
      end
    end
  end

  def test_hole_inside_one_cell_becomes_a_hole
    small_hole = [[[0, 0], [2000, 0], [2000, 2000], [0, 2000]], [[1000, 1000], [1000, 1010], [1010, 1010], [1010, 1000]]]
    _, pieces = cut({ "patch_tiles" => 4 }, small_hole)
    holed = pieces.select { |pc| pc["holes"].any? }
    assert_equal 1, holed.size
    assert_covers_exactly(pieces, small_hole)
  end

  def test_face_edge_exactly_on_a_cell_edge_is_retried
    layout = random_layout
    _, cell = layout.cells.find { |_, poly| poly.size >= 5 }
    face = [cell]
    _, pieces = AT::Patches.build(face, TILE, TILE, settings("patch_tiles" => 2.5))
    assert_covers_exactly(pieces, face, 200)
  end

  def test_each_cell_contains_its_seed_and_patch_at_agrees
    l = random_layout
    l.cells.each do |(i, j), poly|
      p = l.seed_point(i, j)
      assert AT::Geom2D.inside_face?(p, [poly])
      assert_equal [i, j], l.patch_at(p)
    end
  end

  def test_not_a_regular_grid
    sq = [[[0, 0], [2000, 0], [2000, 2000], [0, 2000]]]
    _, pieces = cut({}, sq)
    angles = []
    pieces.each do |pc|
      r = pc["outer"]
      r.each_with_index do |a, i|
        b = r[(i + 1) % r.size]
        next if AT::Geom2D.on_boundary?([(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0], sq, 1e-6)
        angles << (Math.atan2(b[1] - a[1], b[0] - a[0]) * 180 / Math::PI) % 90
      end
    end
    near_axis = angles.count { |t| t < 5 || t > 85 }
    assert near_axis < angles.size * 0.25, "#{near_axis}/#{angles.size} edges run along the axes"
  end

  def test_estimate_is_close
    sq = [[[0, 0], [2000, 0], [2000, 2000], [0, 2000]]]
    l, pieces = cut({}, sq)
    assert_in_delta pieces.size, l.estimate, pieces.size * 0.3
  end

  def test_mapping_ranges
    l = random_layout("rotation" => 30, "scale" => 10, "offset" => 50)
    l.cells.each do |key, _|
      a, b, c, d, = l.mapping(key)
      scale = 1.0 / (Math.hypot(a, c) * TILE)
      rot = Math.atan2(c, a) * 180 / Math::PI
      assert scale.between?(0.9 - 1e-9, 1.1 + 1e-9), scale.to_s
      assert rot.between?(-30 - 1e-6, 30 + 1e-6), rot.to_s
      assert_in_delta 1.0 / TILE, Math.hypot(b, d) * scale, 1e-9, "uniform scale"
    end
  end

  def test_zero_randomness_matches_plain_tiling
    l = random_layout("rotation" => 0, "scale" => 0, "offset" => 0)
    l.cells.each do |key, _|
      u, v = AT::Layout.uv_at(l.mapping(key), [250, 400])
      assert_in_delta 250 / TILE, u, 1e-9
      assert_in_delta 400 / TILE, v, 1e-9
    end
  end

  def test_uv_pairs_reproduce_mapping
    l = random_layout
    key, = l.cells[5]
    map = l.mapping(key)
    pairs = AT::Layout.uv_pairs(map, l.anchor(key), l.patch_size)
    assert_equal 3, pairs.size
    pairs.each { |p, uv| assert_equal AT::Layout.uv_at(map, p), uv }
    flat = random_layout("rotation" => 0, "scale" => 0)
    a, = flat.mapping(flat.cells.first[0])
    assert_in_delta 1.0, a * TILE, 1e-12, "one tile along the texture axis = 1.0 in u"
  end
end

class MirrorLayoutTest < Minitest::Test
  include Fixtures

  def mirror(over = {}) random_layout({ "mode" => "mirror", "patch_tiles" => 2 }.merge(over)) end
  def mirror_cut(over = {}, loops = SLAB) cut({ "mode" => "mirror", "patch_tiles" => 2 }.merge(over), loops) end

  def test_pieces_cover_the_face_exactly
    [SLAB, ELL].each do |loops|
      _, pieces = mirror_cut({}, loops)
      assert_covers_exactly(pieces, loops)
      assert_shared_edges(pieces, loops)
    end
  end

  # Seamless check: along every inside edge both neighbours sample the
  # texture at the same spot (modulo whole repeats).
  def test_continuous_across_every_inside_edge
    l, pieces = mirror_cut("seed" => 7)
    frac = ->(t) { t - t.floor }
    checked = 0
    pieces.each do |pc|
      r = pc["outer"]
      r.each_with_index do |a, i|
        b = r[(i + 1) % r.size]
        mid = [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]
        next if AT::Geom2D.on_boundary?(mid, SLAB, 1e-6)
        vertical = (a[0] - b[0]).abs < 1e-9
        assert(vertical || (a[1] - b[1]).abs < 1e-9, "mirror edges run along the tile lines")
        k1 = l.patch_at(vertical ? [mid[0] - 0.01, mid[1]] : [mid[0], mid[1] - 0.01])
        k2 = l.patch_at(vertical ? [mid[0] + 0.01, mid[1]] : [mid[0], mid[1] + 0.01])
        refute_equal k1, k2
        u1, v1 = AT::Layout.uv_at(l.mapping(k1), mid)
        u2, v2 = AT::Layout.uv_at(l.mapping(k2), mid)
        assert_in_delta 0, [frac.(u1 - u2), 1 - frac.(u1 - u2)].min, 1e-6
        assert_in_delta 0, [frac.(v1 - v2), 1 - frac.(v1 - v2)].min, 1e-6
        checked += 1
      end
    end
    assert checked > 5
  end

  def test_actually_mirrors_something
    l = mirror
    maps = l.cells.map { |k, _| l.mapping(k) }.uniq
    assert maps.size >= 3, maps.inspect
    assert maps.any? { |m| m[0] < 0 } && maps.any? { |m| m[3] < 0 }
  end

  def test_independent_of_face_extents
    small = random_layout({ "mode" => "mirror", "patch_tiles" => 2 }, [[[0, 0], [200, 0], [200, 200], [0, 200]]])
    big = random_layout({ "mode" => "mirror", "patch_tiles" => 2 }, [[[0, 0], [900, 0], [900, 900], [0, 900]]])
    p = [150, 150]
    assert_equal small.mapping(small.patch_at(p)), big.mapping(big.patch_at(p))
  end
end
