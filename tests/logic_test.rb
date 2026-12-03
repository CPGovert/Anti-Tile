# Pure-logic tests (no SketchUp): ruby tests/logic_test.rb
require "minitest/autorun"
LOGIC = File.expand_path("../src/cg_anti_tile/logic", __dir__)
%w[rng geom2d frame settings layout].each { |f| require File.join(LOGIC, f) }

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
    assert_equal AT::Settings::PATCH_DEFAULTS.keys.sort, AT::Settings.patch(nil).keys.sort
  end
end

class RandomLayoutTest < Minitest::Test
  include Fixtures

  def test_same_seed_same_result
    assert_equal random_layout.segments, random_layout.segments
    refute_equal random_layout.segments, random_layout("seed" => 2).segments
  end

  def test_cells_tile_the_plane
    l = random_layout
    total = 0.0
    l.each_cell { |_, _, poly| total += AT::Geom2D.signed_area(poly).abs }
    ir, jr = l.cell_range
    s = l.patch_size
    # interior cells fill the plane: average area ~ s^2
    assert_in_delta s * s, total / (ir.size * jr.size), s * s * 0.15
  end

  def test_each_cell_contains_its_seed_and_patch_at_agrees
    l = random_layout
    l.each_cell do |i, j, poly|
      p = l.seed_point(i, j)
      assert AT::Geom2D.inside_face?(p, [poly.map { |v| v[0, 2] }])
      assert_equal [i, j], l.patch_at(p)
    end
  end

  def test_segments_stay_on_the_face_and_out_of_holes
    segs = random_layout.segments
    assert segs.size > 20
    segs.each do |a, b|
      m = [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]
      assert AT::Geom2D.inside_face?(m, SLAB), "segment midpoint #{m} off the face"
      assert AT::Geom2D.dist(a, b) >= 0.05
    end
  end

  # Points just either side of a split line belong to different patches.
  def test_segments_separate_patches
    l = random_layout
    l.segments.first(40).each do |a, b|
      m = [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]
      len = AT::Geom2D.dist(a, b)
      nx = -(b[1] - a[1]) / len
      ny = (b[0] - a[0]) / len
      refute_equal l.patch_at([m[0] + nx * 0.5, m[1] + ny * 0.5]), l.patch_at([m[0] - nx * 0.5, m[1] - ny * 0.5])
    end
  end

  def test_not_a_regular_grid
    angles = random_layout({}, [[[0, 0], [2000, 0], [2000, 2000], [0, 2000]]]).segments.map do |a, b|
      (Math.atan2(b[1] - a[1], b[0] - a[0]) * 180 / Math::PI) % 90
    end
    near_axis = angles.count { |t| t < 5 || t > 85 }
    assert near_axis < angles.size * 0.25, "#{near_axis}/#{angles.size} edges run along the axes"
  end

  def test_estimate_is_close
    l = random_layout({}, [[[0, 0], [2000, 0], [2000, 2000], [0, 2000]]])
    actual = l.patches.size
    assert_in_delta actual, l.estimate, actual * 0.3
  end

  def test_mapping_ranges
    l = random_layout("rotation" => 30, "scale" => 10, "offset" => 50)
    l.patches.each do |pt|
      a, b, c, d, = pt["map"]
      scale = 1.0 / (Math.hypot(a, c) * TILE)
      rot = Math.atan2(c, a) * 180 / Math::PI
      assert scale.between?(0.9 - 1e-9, 1.1 + 1e-9), scale.to_s
      assert rot.between?(-30 - 1e-6, 30 + 1e-6), rot.to_s
      assert_in_delta 1.0 / TILE, Math.hypot(b, d) * scale, 1e-9, "uniform scale"
    end
  end

  def test_zero_randomness_matches_plain_tiling
    l = random_layout("rotation" => 0, "scale" => 0, "offset" => 0)
    l.patches.each do |pt|
      u, v = AT::Layout.uv_at(pt["map"], [250, 400])
      assert_in_delta 250 / TILE, u, 1e-9
      assert_in_delta 400 / TILE, v, 1e-9
    end
  end

  def test_uv_pairs_reproduce_mapping
    l = random_layout
    pt = l.patches[5]
    pairs = AT::Layout.uv_pairs(pt["map"], l.anchor(pt["key"]), l.patch_size)
    assert_equal 3, pairs.size
    pairs.each { |p, uv| assert_equal AT::Layout.uv_at(pt["map"], p), uv }
    # one tile along the texture's own axis = 1.0 in u
    flat = random_layout("rotation" => 0, "scale" => 0)
    a, = flat.patches.first["map"]
    assert_in_delta 1.0, a * TILE, 1e-12
  end
end

class MirrorLayoutTest < Minitest::Test
  include Fixtures

  def mirror(over = {}) random_layout({ "mode" => "mirror", "patch_tiles" => 2 }.merge(over)) end

  def test_lines_fall_on_tile_edges
    segs = mirror.segments
    refute_empty segs
    segs.each do |a, b|
      if (a[0] - b[0]).abs < 1e-9
        assert_in_delta 0, (a[0] / TILE) - (a[0] / TILE).round, 1e-9
      else
        assert_in_delta 0, (a[1] / TILE) - (a[1] / TILE).round, 1e-9
      end
    end
  end

  # Seamless check: on every split line both neighbours sample the texture
  # at the same spot (modulo whole repeats).
  def test_continuous_across_every_split
    l = mirror("seed" => 7)
    frac = ->(t) { t - t.floor }
    l.segments.each do |a, b|
      [0.2, 0.5, 0.8].each do |t|
        p = [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]
        vertical = (a[0] - b[0]).abs < 1e-9
        p1 = vertical ? [p[0] - 0.01, p[1]] : [p[0], p[1] - 0.01]
        p2 = vertical ? [p[0] + 0.01, p[1]] : [p[0], p[1] + 0.01]
        k1 = l.patch_at(p1)
        k2 = l.patch_at(p2)
        refute_equal k1, k2
        u1, v1 = AT::Layout.uv_at(l.mapping(k1), p)
        u2, v2 = AT::Layout.uv_at(l.mapping(k2), p)
        assert_in_delta 0, [frac.(u1 - u2), 1 - frac.(u1 - u2)].min, 1e-6
        assert_in_delta 0, [frac.(v1 - v2), 1 - frac.(v1 - v2)].min, 1e-6
      end
    end
  end

  def test_actually_mirrors_something
    maps = mirror.patches.map { |p| p["map"] }.uniq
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
