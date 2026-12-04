// Anti-Tile - Bake Non-Repeating Material: the image algorithm.
//
// Plain JavaScript with no DOM, so it runs in SketchUp's panel, in
// bake_test.html and in Node (tests/bake_test.js).
//
// Method: histogram-preserving blending on a triangle grid (Heitz & Neyret,
// "High-Performance By-Example Noise using a Histogram-Preserving Blending
// Operator", 2018):
//   1. prepare(): decorrelate the colours (PCA), then remap each channel so its
//      values follow a Gaussian distribution, and build the inverse lookup table.
//   2. Every output pixel lies in one triangle of a grid. Each triangle corner
//      has its own random offset (and optional rotation) into the source tile.
//      The three samples are blended with weights that keep the variance, so
//      the result isn't washed out, then mapped back through the lookup table.
//      The output therefore keeps the source's colours and contrast.
//   3. Seamless: the grid fits the bake exactly, and corner (i, j) takes its
//      random numbers from its index wrapped by the grid size (a torus), so
//      the baked image itself tiles without a seam.
//   4. Optional large-scale brightness/tint variation and grunge: periodic
//      noise with whole-number frequencies, so it tiles too.
//
// Random numbers use the same hash as logic/rng.rb (keep them identical).
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.AntiTileBake = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";

  // ---------------------------------------------------------------- hashing
  // Port of Rng (logic/rng.rb): lowbias32 mix, Math.imul for 32-bit products.
  function mix(x) {
    x >>>= 0;
    x ^= x >>> 16; x = Math.imul(x, 0x7feb352d) >>> 0;
    x ^= x >>> 15; x = Math.imul(x, 0x846ca68b) >>> 0;
    x ^= x >>> 16;
    return x >>> 0;
  }
  function hash(seed, i = 0, j = 0, k = 0) {
    let h = mix((seed + 0x6A09E667) >>> 0);
    h = mix(h ^ (Math.imul(i, 0x9E3779B1) >>> 0));
    h = mix(h ^ (Math.imul(j, 0x85EBCA77) >>> 0));
    return mix(h ^ (Math.imul(k, 0xC2B2AE3D) >>> 0));
  }
  const float = (seed, i, j, k) => hash(seed, i, j, k) / 4294967296;

  // ---------------------------------------------------------------- maths
  // Standard normal CDF (Abramowitz-Stegun 7.1.26 erf, |error| < 1.5e-7).
  function phi(x) {
    const z = Math.abs(x) / Math.SQRT2, t = 1 / (1 + 0.3275911 * z);
    const e = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * Math.exp(-z * z);
    return x >= 0 ? 0.5 * (1 + e) : 0.5 * (1 - e);
  }
  // Inverse normal CDF (Acklam), for 0 < p < 1.
  function phiInv(p) {
    const a = [-39.69683028665376, 220.9460984245205, -275.9285104469687, 138.3577518672690, -30.66479806614716, 2.506628277459239];
    const b = [-54.47609879822406, 161.5858368580409, -155.6989798598866, 66.80131188771972, -13.28068155288572];
    const c = [-0.007784894002430293, -0.3223964580411365, -2.400758277161838, -2.549732539343734, 4.374664141464968, 2.938163982698783];
    const d = [0.007784695709041462, 0.3224671290700398, 2.445134137142996, 3.754408661907416];
    const lo = 0.02425;
    let q, r;
    if (p < lo) { q = Math.sqrt(-2 * Math.log(p)); return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1); }
    if (p > 1 - lo) { q = Math.sqrt(-2 * Math.log(1 - p)); return -(((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1); }
    q = p - 0.5; r = q * q;
    return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q / (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1);
  }
  // Eigenvectors of a symmetric 3x3 matrix (Jacobi). Returns columns as rows: e[k] = k-th axis.
  function eigen3(m) {
    const a = m.map((r) => r.slice()), v = [[1, 0, 0], [0, 1, 0], [0, 0, 1]];
    for (let sweep = 0; sweep < 50; sweep++) {
      let off = Math.abs(a[0][1]) + Math.abs(a[0][2]) + Math.abs(a[1][2]);
      if (off < 1e-14) break;
      for (const [p, q] of [[0, 1], [0, 2], [1, 2]]) {
        if (Math.abs(a[p][q]) < 1e-18) continue;
        const th = (a[q][q] - a[p][p]) / (2 * a[p][q]);
        const t = Math.sign(th || 1) / (Math.abs(th) + Math.sqrt(th * th + 1));
        const c = 1 / Math.sqrt(t * t + 1), s = t * c;
        for (let k = 0; k < 3; k++) { const akp = a[k][p], akq = a[k][q]; a[k][p] = c * akp - s * akq; a[k][q] = s * akp + c * akq; }
        for (let k = 0; k < 3; k++) { const apk = a[p][k], aqk = a[q][k]; a[p][k] = c * apk - s * aqk; a[q][k] = s * apk + c * aqk; }
        for (let k = 0; k < 3; k++) { const vkp = v[k][p], vkq = v[k][q]; v[k][p] = c * vkp - s * vkq; v[k][q] = s * vkp + c * vkq; }
      }
    }
    return [0, 1, 2].map((k) => [v[0][k], v[1][k], v[2][k]]);
  }
  const smooth = (t) => t * t * (3 - 2 * t);
  const smoothstep = (a, b, x) => { const t = Math.min(1, Math.max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t); };
  const mod = (a, n) => ((a % n) + n) % n;

  // ---------------------------------------------------------------- prepare
  const LUT = 1024;
  const SIGMA = 1 / 6; // Gaussian values: mean 0.5, sd 1/6, so 0..1 holds +-3 sd

  // img: { width, height, data } (RGBA bytes, like ImageData).
  function prepare(img) {
    const w = img.width, h = img.height, n = w * h, src = img.data;
    const mean = [0, 0, 0];
    for (let p = 0; p < n; p++) for (let c = 0; c < 3; c++) mean[c] += src[p * 4 + c] / 255;
    for (let c = 0; c < 3; c++) mean[c] /= n;
    const cov = [[0, 0, 0], [0, 0, 0], [0, 0, 0]];
    for (let p = 0; p < n; p++) {
      const d = [src[p * 4] / 255 - mean[0], src[p * 4 + 1] / 255 - mean[1], src[p * 4 + 2] / 255 - mean[2]];
      for (let r = 0; r < 3; r++) for (let c = 0; c < 3; c++) cov[r][c] += d[r] * d[c];
    }
    const axes = eigen3(cov.map((r) => r.map((v) => v / n)));
    // Project, then Gaussianize each decorrelated channel by rank.
    const gauss = new Float32Array(n * 3), inv = [], proj = new Float32Array(n);
    const order = new Uint32Array(n);
    for (let k = 0; k < 3; k++) {
      const e = axes[k];
      for (let p = 0; p < n; p++) proj[p] = (src[p * 4] / 255 - mean[0]) * e[0] + (src[p * 4 + 1] / 255 - mean[1]) * e[1] + (src[p * 4 + 2] / 255 - mean[2]) * e[2];
      for (let p = 0; p < n; p++) order[p] = p;
      order.sort((x, y) => proj[x] - proj[y]);
      for (let r = 0; r < n; r++) gauss[order[r] * 3 + k] = 0.5 + SIGMA * phiInv((r + 0.5) / n);
      // Inverse table: Gaussian value g -> original projected value.
      const t = new Float32Array(LUT);
      for (let i = 0; i < LUT; i++) {
        const u = phi(((i + 0.5) / LUT - 0.5) / SIGMA);
        t[i] = proj[order[Math.min(n - 1, Math.floor(u * n))]];
      }
      inv.push(t);
    }
    return { width: w, height: h, gauss, inv, mean, axes };
  }

  // Area-average downscale (each output pixel = mean of the source area it
  // covers, with wrap-around since the source tiles).
  function downsample(img, w, h) {
    const sw = img.width, sh = img.height, src = img.data, out = new Uint8ClampedArray(w * h * 4);
    const fx = sw / w, fy = sh / h;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const x0 = x * fx, x1 = x0 + fx, y0 = y * fy, y1 = y0 + fy;
      let r = 0, g = 0, b = 0, tw = 0;
      for (let yy = Math.floor(y0); yy < y1; yy++) {
        const wy = Math.min(yy + 1, y1) - Math.max(yy, y0); if (wy <= 0) continue;
        for (let xx = Math.floor(x0); xx < x1; xx++) {
          const wx = Math.min(xx + 1, x1) - Math.max(xx, x0); if (wx <= 0) continue;
          const p = ((yy % sh) * sw + (xx % sw)) * 4, wgt = wx * wy;
          r += src[p] * wgt; g += src[p + 1] * wgt; b += src[p + 2] * wgt; tw += wgt;
        }
      }
      const q = (y * w + x) * 4; out[q] = r / tw; out[q + 1] = g / tw; out[q + 2] = b / tw; out[q + 3] = 255;
    }
    return { width: w, height: h, data: out };
  }

  // The prepared source for a bake of `size` px covering `tiles` tiles. When
  // the bake has fewer pixels per tile than the source, the source is shrunk
  // to match first; sampling the full-size source point by point aliases
  // (grainy "worms" instead of soft, correct detail - Chris's 240' bake).
  function modelFor(img, size, tiles, cache) {
    const per = size / tiles;
    let w = img.width, h = img.height;
    if (per < w * 0.9) { w = Math.max(8, Math.round(per)); h = Math.max(8, Math.round(per * img.height / img.width)); }
    const key = w + "x" + h;
    if (cache && cache[key]) return cache[key];
    const m = prepare(w === img.width && h === img.height ? img : downsample(img, w, h));
    if (cache) cache[key] = m;
    return m;
  }

  // ---------------------------------------------------------------- noise
  // Value noise that repeats every `per` lattice cells (per is a whole number).
  function vnoise(seed, x, y, per) {
    const xi = Math.floor(x), yi = Math.floor(y), fx = smooth(x - xi), fy = smooth(y - yi);
    const x0 = mod(xi, per), x1 = mod(xi + 1, per), y0 = mod(yi, per), y1 = mod(yi + 1, per);
    const a = float(seed, x0, y0, 9), b = float(seed, x1, y0, 9), c = float(seed, x0, y1, 9), d = float(seed, x1, y1, 9);
    return (a + (b - a) * fx) * (1 - fy) + (c + (d - c) * fx) * fy;
  }
  // Fractal noise in -1..1 over u, v in 0..1 (one bake period), base frequency f.
  function fbm(seed, u, v, f, octaves, gain = 0.5) {
    let sum = 0, amp = 1, norm = 0;
    for (let o = 0; o < octaves; o++) {
      const fr = f << o;
      sum += amp * (vnoise(seed + o * 101, u * fr, v * fr, fr) * 2 - 1);
      norm += amp; amp *= gain;
    }
    return sum / norm * 1.6; // value noise rarely reaches the ends; stretch a bit
  }

  // Smooth random field in about -1..1 that repeats over the bake: a sum of
  // waves with whole-number wave vectors (so it tiles), in every direction,
  // with random phases and strengths. No lattice, so no stripes or grid even at
  // low frequencies. Several octaves around `f` cycles per bake (half size up
  // to 8x smaller), weaker as they get smaller, like real ground; a single
  // band of sizes made an even "hammered metal" pattern (Chris's test).
  function waves(seed, f, maxK = 128) {
    const list = [];
    let energy = 0, n = 0;
    for (let o = -1; o <= 3; o++) {
      const c = f * Math.pow(2, o), lo = Math.max(1, c / Math.SQRT2), hi = Math.min(maxK, c * Math.SQRT2);
      if (hi < lo) continue;
      const R = Math.ceil(hi), cand = [];
      for (let kx = 0; kx <= R; kx++) for (let ky = -R; ky <= R; ky++) {
        if (kx === 0 && ky <= 0) continue; // (k) and (-k) are the same wave
        const k = Math.hypot(kx, ky);
        if (k >= lo && k <= hi) cand.push([kx, ky, k]);
      }
      const pick = cand.map((cd, i) => [float(seed, i, o + 7, 5), cd]).sort((x, y) => x[0] - y[0]).slice(0, 24).map((x) => x[1]);
      const octave = (o < 0 ? 0.6 : 1) * f / c; // weaker as the waves get smaller
      for (const [kx, ky] of pick) {
        const a = octave * (0.4 + 1.2 * float(seed, kx, ky, 7)) / Math.sqrt(pick.length);
        list.push([kx, ky, a, float(seed, kx, ky, 6) * Math.PI * 2]);
        energy += a * a / 2; n++;
      }
    }
    return { list, norm: n ? 1 / (2 * Math.sqrt(energy)) : 0 }; // ~ +-1 at 2 standard deviations
  }
  function waveAt(w, u, v) {
    let s = 0;
    for (const [kx, ky, a, ph] of w.list) s += a * Math.cos(2 * Math.PI * (kx * u + ky * v) + ph);
    return s * w.norm;
  }

  // waveAt at every pixel centre of a res x res grid, without a cosine per
  // pixel: cos(A + B) = cosA cosB - sinA sinB with A from the column (kx u)
  // and B from the row (ky v + phase), tabled once per wave.
  function waveGrid(w, res) {
    const out = new Float32Array(res * res), cu = new Float32Array(res), su = new Float32Array(res);
    const cv = new Float32Array(res), sv = new Float32Array(res);
    for (const [kx, ky, a, ph] of w.list) {
      const s = a * w.norm;
      for (let i = 0; i < res; i++) {
        const t = (i + 0.5) / res, A = 2 * Math.PI * kx * t, Bv = 2 * Math.PI * ky * t + ph;
        cu[i] = Math.cos(A); su[i] = Math.sin(A); cv[i] = s * Math.cos(Bv); sv[i] = s * Math.sin(Bv);
      }
      for (let y = 0; y < res; y++) {
        const c = cv[y], sn = sv[y], row = y * res;
        for (let x = 0; x < res; x++) out[row + x] += cu[x] * c - su[x] * sn;
      }
    }
    return out;
  }

  // Low-resolution fields for variation and grunge (they're smooth), sampled
  // bilinearly with wrap-around while baking.
  function fields(o, res) {
    const bakeFt = o.tiles * o.tileFt;
    // Variation must be clearly smaller than the bake, or the bake's own
    // repeat shows as big light/dark spots in a grid.
    const fv = Math.max(1.5, bakeFt / Math.max(0.1, o.varSizeFt));
    const wb = waves(o.seed + 1000, fv, res / 4), wt = waves(o.seed + 2000, fv * 0.8, res / 4);
    // Grunge blotches: the same wave sum (round, irregular shapes; the old
    // value noise made angular, diamond-like blotches), cut off by a threshold.
    const fg = Math.max(1.5, bakeFt / Math.max(0.1, o.grungeSizeFt));
    const wg = o.grunge > 0 ? waves(o.seed + 3000, fg, res / 4) : null;
    const n2 = res * res, cover = o.grunge; // 0..1
    const bri = o.brightness > 0 ? waveGrid(wb, res) : new Float32Array(n2);
    const tint = o.tint > 0 ? waveGrid(wt, res) : new Float32Array(n2);
    const dirt = cover > 0 ? waveGrid(wg, res) : new Float32Array(n2);
    const t0 = 0.55 - cover * 1.1;
    if (cover > 0) for (let p = 0; p < n2; p++) dirt[p] = smoothstep(t0, t0 + 0.45, dirt[p]);
    // Zero average, so the bake keeps the source's overall tone.
    for (const a of [bri, tint]) { let m = 0; for (let p = 0; p < a.length; p++) m += a[p]; m /= a.length; for (let p = 0; p < a.length; p++) a[p] -= m; }
    return { res, bri, tint, dirt };
  }
  function sampleField(f, a, u, v) {
    const r = f.res, x = u * r - 0.5, y = v * r - 0.5, xi = Math.floor(x), yi = Math.floor(y), fx = x - xi, fy = y - yi;
    const x0 = mod(xi, r), x1 = mod(xi + 1, r), y0 = mod(yi, r) * r, y1 = mod(yi + 1, r) * r;
    return (a[y0 + x0] * (1 - fx) + a[y0 + x1] * fx) * (1 - fy) + (a[y1 + x0] * (1 - fx) + a[y1 + x1] * fx) * fy;
  }

  // ---------------------------------------------------------------- bake
  const DEFAULTS = {
    tiles: 8,          // the bake covers tiles x tiles copies of the source
    tileFt: 5,         // real size of one source tile (feet) - for variation/grunge sizes
    cell: 0.5,         // triangle size, in source tiles
    softness: 0.5,     // 0 = crisp transitions, 1 = soft (more blending)
    rotate: true,      // each triangle corner also gets a random rotation
    seed: 1,
    brightness: 0.08,  // large-scale brightness variation (+-)
    tint: 0.03,        // large-scale warm/cool variation (+-)
    varSizeFt: 25,     // size of those variations (feet)
    grunge: 0,         // grunge coverage 0..1
    grungeSizeFt: 8,
    grungeColor: [0.36, 0.30, 0.24], // multiply colour; 0.5 grey = no change
    grungeStrength: 0.6,
  };

  function grid(o) {
    const nx = Math.max(2, Math.round(o.tiles / o.cell));
    const ny = Math.max(2, 2 * Math.round(nx / Math.sqrt(3))); // even, near-equilateral
    return { nx, ny };
  }

  // Everything that doesn't depend on the pixel: grid, fields, settings.
  function plan(model, opts, size) {
    const o = Object.assign({}, DEFAULTS, opts || {});
    const g = grid(o);
    const gamma = 1 + (1 - o.softness) * 7; // weight exponent: 1 (soft) .. 8 (crisp)
    const needFields = o.brightness > 0 || o.tint > 0 || o.grunge > 0;
    return { model, o, size, nx: g.nx, ny: g.ny, gamma, f: needFields ? fields(o, Math.min(512, Math.max(64, size >> 1))) : null };
  }

  // Bake the rectangle x0..x0+w, y0..y0+h of a size x size image into out
  // (RGBA bytes, w*h*4). Call it in strips to keep the page responsive.
  function bakeRect(pl, x0, y0, w, h, out) {
    const { model: m, o, size, nx, ny, gamma, f } = pl;
    const sw = m.width, sh = m.height, G = m.gauss, inv0 = m.inv[0], inv1 = m.inv[1], inv2 = m.inv[2];
    const ax = m.axes, mean = m.mean, N = o.tiles;
    const vert = new Float64Array(9); // per corner: offset u, offset v, cos, sin ... cached per triangle
    const gs = new Float64Array(9);
    const cos = new Float64Array(3), sin = new Float64Array(3), ou = new Float64Array(3), ov = new Float64Array(3), pu = new Float64Array(3), pv = new Float64Array(3), wt = new Float64Array(3);
    const half = ny / 2;
    let lastKey = NaN;
    const corner = (k, i, j) => {
      const q = Math.floor(j / ny), jj = j - q * ny, ii = mod(i + q * half, nx);
      ou[k] = float(o.seed, ii, jj, 0); ov[k] = float(o.seed, ii, jj, 1);
      const a = o.rotate ? float(o.seed, ii, jj, 2) * Math.PI * 2 : 0;
      cos[k] = Math.cos(a); sin[k] = Math.sin(a);
      pu[k] = (i + 0.5 * j) / nx * N; pv[k] = j / ny * N; // corner position, in tiles
    };
    for (let yy = 0; yy < h; yy++) {
      const v = (y0 + yy + 0.5) / size, sy = v * ny, j = Math.floor(sy), fy = sy - j;
      for (let xx = 0; xx < w; xx++) {
        const u = (x0 + xx + 0.5) / size, sx = u * nx - 0.5 * sy, i = Math.floor(sx), fx = sx - i;
        const upper = fx + fy >= 1;
        const key = (i * 4099 + j) * 2 + (upper ? 1 : 0);
        if (key !== lastKey) {
          if (!upper) { corner(0, i, j); corner(1, i + 1, j); corner(2, i, j + 1); }
          else { corner(0, i + 1, j + 1); corner(1, i + 1, j); corner(2, i, j + 1); }
          lastKey = key;
        }
        if (!upper) { wt[0] = 1 - fx - fy; wt[1] = fx; wt[2] = fy; }
        else { wt[0] = fx + fy - 1; wt[1] = 1 - fy; wt[2] = 1 - fx; }
        let ws = 0, w2 = 0;
        for (let k = 0; k < 3; k++) { const t = Math.pow(Math.max(0, wt[k]), gamma); wt[k] = t; ws += t; }
        for (let k = 0; k < 3; k++) { wt[k] /= ws; w2 += wt[k] * wt[k]; }
        const pu0 = u * N, pv0 = v * N, norm = 1 / Math.sqrt(w2);
        let g0 = 0, g1 = 0, g2 = 0;
        for (let k = 0; k < 3; k++) {
          if (wt[k] < 1e-4) continue;
          const du = pu0 - pu[k], dv = pv0 - pv[k];
          let su = (cos[k] * du - sin[k] * dv) + ou[k], sv = (sin[k] * du + cos[k] * dv) + ov[k];
          su = (su - Math.floor(su)) * sw - 0.5; sv = (sv - Math.floor(sv)) * sh - 0.5;
          const xi = Math.floor(su), yi = Math.floor(sv), ex = su - xi, ey = sv - yi;
          const xa = xi < 0 ? sw - 1 : xi, xb = xi + 1 >= sw ? 0 : xi + 1, ya = (yi < 0 ? sh - 1 : yi) * sw, yb = (yi + 1 >= sh ? 0 : yi + 1) * sw;
          const p00 = (ya + xa) * 3, p10 = (ya + xb) * 3, p01 = (yb + xa) * 3, p11 = (yb + xb) * 3;
          const c00 = (1 - ex) * (1 - ey), c10 = ex * (1 - ey), c01 = (1 - ex) * ey, c11 = ex * ey;
          const wk = wt[k];
          g0 += wk * (G[p00] * c00 + G[p10] * c10 + G[p01] * c01 + G[p11] * c11 - 0.5);
          g1 += wk * (G[p00 + 1] * c00 + G[p10 + 1] * c10 + G[p01 + 1] * c01 + G[p11 + 1] * c11 - 0.5);
          g2 += wk * (G[p00 + 2] * c00 + G[p10 + 2] * c10 + G[p01 + 2] * c01 + G[p11 + 2] * c11 - 0.5);
        }
        // Variance-preserving blend, then back through the inverse tables.
        const l0 = lut(inv0, g0 * norm + 0.5), l1 = lut(inv1, g1 * norm + 0.5), l2 = lut(inv2, g2 * norm + 0.5);
        let r = mean[0] + ax[0][0] * l0 + ax[1][0] * l1 + ax[2][0] * l2;
        let gg = mean[1] + ax[0][1] * l0 + ax[1][1] * l1 + ax[2][1] * l2;
        let b = mean[2] + ax[0][2] * l0 + ax[1][2] * l1 + ax[2][2] * l2;
        if (f) {
          if (o.brightness > 0) { const s = 1 + o.brightness * sampleField(f, f.bri, u, v); r *= s; gg *= s; b *= s; }
          if (o.tint > 0) { const t = o.tint * sampleField(f, f.tint, u, v); r *= 1 + t; gg *= 1 + t * 0.3; b *= 1 - t; }
          if (o.grunge > 0) {
            const d = sampleField(f, f.dirt, u, v) * o.grungeStrength, gc = o.grungeColor;
            r += (r * gc[0] * 2 - r) * d; gg += (gg * gc[1] * 2 - gg) * d; b += (b * gc[2] * 2 - b) * d;
          }
        }
        const q = (yy * w + xx) * 4;
        out[q] = r * 255 + 0.5; out[q + 1] = gg * 255 + 0.5; out[q + 2] = b * 255 + 0.5; out[q + 3] = 255;
      }
    }
    return out;
  }
  function lut(t, g) {
    const x = Math.min(LUT - 1, Math.max(0, g * LUT - 0.5)), i = Math.floor(x), fr = x - i;
    return i + 1 < LUT ? t[i] + (t[i + 1] - t[i]) * fr : t[i];
  }

  // Whole image (Node tests, small previews).
  function bake(model, opts, size) {
    const pl = plan(model, opts, size);
    return { width: size, height: size, data: bakeRect(pl, 0, 0, size, size, new Uint8ClampedArray(size * size * 4)) };
  }

  return { mix, hash, float, phi, phiInv, eigen3, prepare, downsample, modelFor, plan, bakeRect, bake, fbm, waves, waveAt, grid, waveGrid, DEFAULTS, LUT };
});
