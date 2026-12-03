/* Anti-Tile preview: draws a face's patches with the real texture, the same
   way SketchUp will map it. Data comes from Ruby (main.rb preview_data):
     loops   [[[x, y], ...], ...]  face outline + holes, in inches on the face plane
     patches [{ poly: [[x, y], ...], holes: [...], map: [a, b, c, d, e, f] }]  exact patch shapes;
             u = a*x + b*y + e, v = c*x + d*y + f
     tile    [w, h]  texture size in inches (1.0 in u/v = one repeat)  */
(function () {
  "use strict";

  // Pattern matrix for a patch: image pixels -> face plane (inverse of the UV map).
  function patternMatrix(map, w, h) {
    const [a, b, c, d, e, f] = map;
    const det = a * d - b * c;
    const p = d / det, q = -b / det, r = -c / det, s = a / det;
    // image y runs down, v runs up
    return new DOMMatrix([p / w, r / w, -q / h, -s / h, -p * e - q * f, -r * e - s * f]);
  }

  function pathLoops(ctx, loops) {
    ctx.beginPath();
    loops.forEach((l) => {
      l.forEach((pt, i) => (i ? ctx.lineTo(pt[0], pt[1]) : ctx.moveTo(pt[0], pt[1])));
      ctx.closePath();
    });
  }

  function draw(canvas, data, img, opts) {
    const dpr = window.devicePixelRatio || 1;
    const cw = canvas.clientWidth, ch = canvas.clientHeight;
    canvas.width = Math.round(cw * dpr);
    canvas.height = Math.round(ch * dpr);
    const ctx = canvas.getContext("2d");
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.fillStyle = "#2b2f36";
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    if (!data || !data.loops) return;

    const pts = data.loops.flat();
    const xs = pts.map((p) => p[0]), ys = pts.map((p) => p[1]);
    const x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys);
    const pad = 10 * dpr;
    const k = Math.min((canvas.width - 2 * pad) / (x1 - x0 || 1), (canvas.height - 2 * pad) / (y1 - y0 || 1));
    const ox = (canvas.width - (x1 - x0) * k) / 2, oy = (canvas.height - (y1 - y0) * k) / 2;
    const view = new DOMMatrix([k, 0, 0, -k, ox - x0 * k, canvas.height - oy + y0 * k]); // y up

    ctx.setTransform(view);
    pathLoops(ctx, data.loops);
    ctx.save();
    ctx.clip("evenodd");
    const [tw, th] = data.tile;
    const plain = [1 / tw, 0, 0, 1 / th, 0, 0];
    if (img && img.naturalWidth) {
      const pat = ctx.createPattern(img, "repeat");
      const fillWith = (map) => {
        pat.setTransform(patternMatrix(map, img.naturalWidth, img.naturalHeight));
        ctx.fillStyle = pat;
        ctx.fillRect(x0, y0, x1 - x0, y1 - y0);
      };
      if (opts.before || !data.patches) {
        fillWith(plain);
      } else {
        data.patches.forEach((pt) => {
          ctx.save();
          pathLoops(ctx, [pt.poly].concat(pt.holes || []));
          ctx.clip("evenodd");
          fillWith(pt.map);
          ctx.restore();
        });
      }
    } else {
      ctx.fillStyle = "#555b66";
      ctx.fillRect(x0, y0, x1 - x0, y1 - y0);
    }
    if (opts.edges && !opts.before && data.patches) {
      ctx.lineWidth = 1.2 * dpr / k;
      ctx.strokeStyle = "rgba(255,255,255,.55)";
      data.patches.forEach((pt) => { pathLoops(ctx, [pt.poly].concat(pt.holes || [])); ctx.stroke(); });
    }
    ctx.restore();
    ctx.lineWidth = 2 * dpr / k;
    ctx.strokeStyle = "#f5a524";
    pathLoops(ctx, data.loops);
    ctx.stroke();
  }

  // Rough "is this texture seamless?" test: compare opposite edges with the
  // ordinary difference between neighbouring pixel columns/rows. Returns
  // { lr, tb }: ~1 = edges match like any other neighbours; >3 = visible seam.
  function seamScore(img) {
    const n = 256;
    const c = document.createElement("canvas");
    c.width = c.height = n;
    const g = c.getContext("2d", { willReadFrequently: true });
    g.drawImage(img, 0, 0, n, n);
    const px = g.getImageData(0, 0, n, n).data;
    const at = (x, y) => { const i = (y * n + x) * 4; return 0.3 * px[i] + 0.59 * px[i + 1] + 0.11 * px[i + 2]; };
    let lr = 0, tb = 0, nx = 0, ny = 0;
    for (let t = 0; t < n; t++) {
      lr += Math.abs(at(0, t) - at(n - 1, t));
      tb += Math.abs(at(t, 0) - at(t, n - 1));
      for (let s = 1; s < n - 1; s += 17) {
        nx += Math.abs(at(s, t) - at(s + 1, t));
        ny += Math.abs(at(t, s) - at(t, s + 1));
      }
    }
    const per = Math.ceil((n - 2) / 17);
    const avgX = nx / (n * per) + 0.5, avgY = ny / (n * per) + 0.5;
    return { lr: lr / n / avgX, tb: tb / n / avgY };
  }

  window.AntiTilePreview = { draw, seamScore, patternMatrix };
})();
