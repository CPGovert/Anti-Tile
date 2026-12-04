// Tests for the bake algorithm (src/*/ui/bake.js):  node --test tests/
const test = require("node:test");
const assert = require("node:assert/strict");
const path = require("path");
const fs = require("fs");
const dir = fs.readdirSync(path.join(__dirname, "..", "src")).find((d) => fs.existsSync(path.join(__dirname, "..", "src", d, "ui", "bake.js")));
const B = require(path.join(__dirname, "..", "src", dir, "ui", "bake.js"));

// A seamless "gravel" source: stones stamped with wrap-around, plus one big
// dark blotch that makes a plain repeat obvious.
function gravel(n = 128, seed = 7) {
  const d = new Float32Array(n * n * 3);
  for (let p = 0; p < n * n; p++) { d[p * 3] = 0.54; d[p * 3 + 1] = 0.5; d[p * 3 + 2] = 0.44; }
  let s = seed; const r = () => (s = (s * 16807) % 2147483647) / 2147483647;
  const stamp = (cx, cy, rad, col, a) => {
    for (let y = Math.floor(cy - rad); y <= cy + rad; y++) for (let x = Math.floor(cx - rad); x <= cx + rad; x++) {
      if ((x - cx) ** 2 + (y - cy) ** 2 > rad * rad) continue;
      const p = (((y % n) + n) % n) * n + (((x % n) + n) % n);
      for (let c = 0; c < 3; c++) d[p * 3 + c] = d[p * 3 + c] * (1 - a) + col[c] * a;
    }
  };
  for (let i = 0; i < 160; i++) { const v = 0.35 + r() * 0.45; stamp(r() * n, r() * n, 1 + r() * n / 30, [v, v * 0.94, v * 0.85], 1); }
  stamp(n * 0.3, n * 0.35, n * 0.14, [0.16, 0.12, 0.08], 0.35);
  const out = new Uint8ClampedArray(n * n * 4);
  for (let p = 0; p < n * n; p++) { for (let c = 0; c < 3; c++) out[p * 4 + c] = d[p * 3 + c] * 255; out[p * 4 + 3] = 255; }
  return { width: n, height: n, data: out };
}
const SRC = gravel();
const MODEL = B.prepare(SRC);
const PLAIN = { brightness: 0, tint: 0, grunge: 0 };

function stats(img) {
  const n = img.width * img.height, m = [0, 0, 0], s = [0, 0, 0];
  for (let p = 0; p < n; p++) for (let c = 0; c < 3; c++) m[c] += img.data[p * 4 + c];
  for (let c = 0; c < 3; c++) m[c] /= n;
  for (let p = 0; p < n; p++) for (let c = 0; c < 3; c++) s[c] += (img.data[p * 4 + c] - m[c]) ** 2;
  return { mean: m, sd: s.map((v) => Math.sqrt(v / n)) };
}
const px = (img, x, y, c) => img.data[(y * img.width + x) * 4 + c];
// Mean difference between column a and column b (and the same for rows).
function colDiff(img, a, b) { let t = 0; for (let y = 0; y < img.height; y++) for (let c = 0; c < 3; c++) t += Math.abs(px(img, a, y, c) - px(img, b, y, c)); return t / img.height / 3; }
function rowDiff(img, a, b) { let t = 0; for (let x = 0; x < img.width; x++) for (let c = 0; c < 3; c++) t += Math.abs(px(img, x, a, c) - px(img, x, b, c)); return t / img.width / 3; }
// Correlation of the image with itself shifted by (dx, dy), on the red channel.
function selfCorr(img, dx, dy) {
  const w = img.width, h = img.height; let sa = 0, sb = 0, sab = 0, saa = 0, sbb = 0, n = 0;
  for (let y = 0; y < h; y += 2) for (let x = 0; x < w; x += 2) {
    const a = px(img, x, y, 0), b = px(img, (x + dx) % w, (y + dy) % h, 0);
    sa += a; sb += b; sab += a * b; saa += a * a; sbb += b * b; n++;
  }
  const cov = sab / n - sa / n * sb / n; return cov / Math.sqrt((saa / n - (sa / n) ** 2) * (sbb / n - (sb / n) ** 2));
}

test("hash matches the Ruby Rng (logic/rng.rb reference values)", () => {
  assert.deepEqual([B.hash(0), B.hash(1, 2, 3, 4), B.hash(123456, -1, -2, 7)], [3760792759, 36053939, 2942633689]);
});

test("inverse normal and normal CDF agree", () => {
  for (const p of [0.001, 0.02, 0.3, 0.5, 0.77, 0.99]) assert.ok(Math.abs(B.phi(B.phiInv(p)) - p) < 1e-5, String(p));
});

test("PCA axes are orthonormal", () => {
  const e = MODEL.axes;
  for (let a = 0; a < 3; a++) for (let b = 0; b < 3; b++) {
    const d = e[a][0] * e[b][0] + e[a][1] * e[b][1] + e[a][2] * e[b][2];
    assert.ok(Math.abs(d - (a === b ? 1 : 0)) < 1e-9);
  }
});

test("keeps the source's colours and contrast (not washed out)", () => {
  const out = B.bake(MODEL, Object.assign({ tiles: 4, seed: 3 }, PLAIN), 256);
  const a = stats(SRC), b = stats(out);
  for (let c = 0; c < 3; c++) {
    assert.ok(Math.abs(a.mean[c] - b.mean[c]) < 4, `mean ch${c}: ${a.mean[c]} vs ${b.mean[c]}`);
    assert.ok(b.sd[c] > a.sd[c] * 0.8 && b.sd[c] < a.sd[c] * 1.2, `contrast ch${c}: ${a.sd[c]} vs ${b.sd[c]}`);
  }
});

for (const [name, opts] of [["plain", PLAIN], ["with variation and grunge", { brightness: 0.15, tint: 0.05, grunge: 0.6 }]]) {
  test(`the bake tiles seamlessly (${name})`, () => {
    const S = 192, out = B.bake(MODEL, Object.assign({ tiles: 4, seed: 11, varSizeFt: 7, grungeSizeFt: 3 }, opts), S);
    const inner = [], innerR = [];
    for (let x = 1; x < S; x += 7) { inner.push(colDiff(out, x - 1, x)); innerR.push(rowDiff(out, x - 1, x)); }
    const avg = (a) => a.reduce((s, v) => s + v, 0) / a.length;
    assert.ok(colDiff(out, S - 1, 0) < avg(inner) * 1.35, `left/right edge ${colDiff(out, S - 1, 0)} vs inside ${avg(inner)}`);
    assert.ok(rowDiff(out, S - 1, 0) < avg(innerR) * 1.35, `top/bottom edge ${rowDiff(out, S - 1, 0)} vs inside ${avg(innerR)}`);
  });
}

test("no repeat inside the bake (unlike a plain repeat)", () => {
  const S = 256, tiles = 4, out = B.bake(MODEL, Object.assign({ tiles, seed: 5 }, PLAIN), S);
  const step = S / tiles;
  assert.ok(Math.abs(selfCorr(out, step, 0)) < 0.25, `shifted by one tile: corr ${selfCorr(out, step, 0)}`);
  assert.ok(Math.abs(selfCorr(out, 0, step)) < 0.25);
});

test("same seed, same bake; new seed, different bake", () => {
  const a = B.bake(MODEL, { tiles: 4, seed: 9 }, 64), b = B.bake(MODEL, { tiles: 4, seed: 9 }, 64), c = B.bake(MODEL, { tiles: 4, seed: 10 }, 64);
  assert.deepEqual(a.data, b.data);
  assert.notDeepEqual(a.data, c.data);
});

test("baking in strips gives the same pixels as all at once", () => {
  const S = 96, opts = { tiles: 4, seed: 2, grunge: 0.5 }, whole = B.bake(MODEL, opts, S);
  const pl = B.plan(MODEL, opts, S), strip = new Uint8ClampedArray(S * 20 * 4);
  B.bakeRect(pl, 0, 40, S, 20, strip);
  assert.deepEqual(strip, whole.data.slice(40 * S * 4, 60 * S * 4));
});

test("variation and grunge change the image but stay subtle by default", () => {
  const plain = B.bake(MODEL, Object.assign({ tiles: 4, seed: 4 }, PLAIN), 128), varied = B.bake(MODEL, { tiles: 4, seed: 4 }, 128);
  const a = stats(plain), b = stats(varied);
  assert.notDeepEqual(plain.data, varied.data);
  for (let c = 0; c < 3; c++) assert.ok(Math.abs(a.mean[c] - b.mean[c]) < 6);
  const dirty = stats(B.bake(MODEL, { tiles: 4, seed: 4, grunge: 0.8 }, 128));
  assert.ok(dirty.mean[0] < b.mean[0], "grunge darkens");
});

test("grid fits the bake exactly (even rows, near-equilateral)", () => {
  for (const t of [4, 6, 8, 12, 16]) for (const cell of [0.25, 0.5, 1]) {
    const g = B.grid({ tiles: t, cell });
    assert.equal(g.ny % 2, 0);
    const ratio = (t / g.ny) / ((t / g.nx) * Math.sqrt(3) / 2);
    assert.ok(ratio > 0.8 && ratio < 1.25, `${t} ${cell}: ${ratio}`);
  }
});

test("a bake with fewer pixels per tile than the source averages instead of aliasing", () => {
  // 1-pixel checkerboard: correctly shrunk it is flat grey; point-sampled it's noise.
  const n = 64, d = new Uint8ClampedArray(n * n * 4);
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) { const v = (x + y) % 2 ? 230 : 30, p = (y * n + x) * 4; d[p] = d[p + 1] = d[p + 2] = v; d[p + 3] = 255; }
  const img = { width: n, height: n, data: d }, tiles = 16, size = 128; // 8 px per tile, source has 64
  const naive = stats(B.bake(B.prepare(img), Object.assign({ tiles }, PLAIN), size));
  const m = B.modelFor(img, size, tiles);
  assert.equal(m.width, 8);
  const good = stats(B.bake(m, Object.assign({ tiles }, PLAIN), size));
  assert.ok(naive.sd[0] > 40, `point sampling is noisy: ${naive.sd[0]}`);
  assert.ok(good.sd[0] < 3, `shrunk first: flat (${good.sd[0]})`);
  assert.ok(Math.abs(good.mean[0] - 130) < 3, `same average colour: ${good.mean[0]}`);
});

test("modelFor keeps the full source when the bake is as sharp, and caches", () => {
  const cache = {};
  const a = B.modelFor(SRC, 1024, 8, cache), b = B.modelFor(SRC, 1024, 8, cache);
  assert.equal(a.width, SRC.width);
  assert.equal(a, b);
});

test("waveGrid matches waveAt at every pixel (fast path, same pattern)", () => {
  const w = B.waves(11, 5, 64), g = B.waveGrid(w, 48);
  for (let y = 0; y < 48; y += 5) for (let x = 0; x < 48; x += 3)
    assert.ok(Math.abs(g[y * 48 + x] - B.waveAt(w, (x + 0.5) / 48, (y + 0.5) / 48)) < 1e-5);
});
