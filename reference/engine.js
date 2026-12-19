// Reference engine from the Chrome extension. Used only to verify the Swift port (scripts/verify_port.sh).
const N = 512;
function hash(i, j, seed) { let h = (Math.imul(i, 374761393) + Math.imul(j, 668265263) + Math.imul(seed, 1442695041)) | 0; h = Math.imul(h ^ (h >>> 13), 1274126177); h ^= h >>> 16; return (h >>> 0) / 4294967296; }
function rng(seed) { let s = seed >>> 0 || 1; return () => { s = (s + 0x6d2b79f5) | 0; let t = Math.imul(s ^ (s >>> 15), 1 | s); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; }
const smooth = t => t * t * t * (t * (t * 6 - 15) + 10);
function valueLayer(out, px, py, seed, amp, ridged) {
  px = Math.max(1, Math.min(N, px | 0)); py = Math.max(1, Math.min(N, py | 0));
  const gx = new Float32Array(px * py), gy = new Float32Array(px * py);
  for (let j = 0; j < py; j++) for (let i = 0; i < px; i++) { const a = hash(i, j, seed) * Math.PI * 2; gx[j * px + i] = Math.cos(a); gy[j * px + i] = Math.sin(a); }
  const cw = N / px, ch = N / py;
  const xi0 = new Int32Array(N), xi1 = new Int32Array(N), xf = new Float32Array(N), xt = new Float32Array(N);
  for (let x = 0; x < N; x++) { const f = x / cw, i = Math.floor(f); xi0[x] = i % px; xi1[x] = (i + 1) % px; xf[x] = f - i; xt[x] = smooth(f - i); }
  for (let y = 0; y < N; y++) {
    const f = y / ch, j = Math.floor(f), fy = f - j, ty = smooth(fy);
    const r0 = (j % py) * px, r1 = ((j + 1) % py) * px, row = y * N;
    for (let x = 0; x < N; x++) {
      const fx = xf[x], t = xt[x];
      const k00 = r0 + xi0[x], k10 = r0 + xi1[x], k01 = r1 + xi0[x], k11 = r1 + xi1[x];
      const n00 = gx[k00] * fx + gy[k00] * fy, n10 = gx[k10] * (fx - 1) + gy[k10] * fy;
      const n01 = gx[k01] * fx + gy[k01] * (fy - 1), n11 = gx[k11] * (fx - 1) + gy[k11] * (fy - 1);
      const top = n00 + (n10 - n00) * t, bot = n01 + (n11 - n01) * t;
      let v = (top + (bot - top) * ty) * 1.4; if (ridged) v = 1 - Math.abs(v) * 2;
      out[row + x] += v * amp;
    }
  }
}
function fbm(out, px, py, octaves, gain, seed, amp, ridged) { let a = amp; for (let o = 0; o < octaves; o++) { valueLayer(out, px, py, seed + o * 101, a, ridged); px *= 2; py *= 2; a *= gain; if (px > N && py > N) break; } }
function white(out, amp, seed) { const r = rng(seed); for (let k = 0; k < out.length; k++) out[k] += (r() + r() - 1) * amp; }
function worley(out, cells, seed, amp, mode) {
  const r = rng(seed), cs = N / cells; const pts = new Float32Array(cells * cells * 2);
  for (let k = 0; k < cells * cells; k++) { pts[2 * k] = r(); pts[2 * k + 1] = r(); }
  for (let y = 0; y < N; y++) { const cy = Math.floor(y / cs);
    for (let x = 0; x < N; x++) { const cx = Math.floor(x / cs); let f1 = 1e9, f2 = 1e9;
      for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
        const gx = cx + dx, gy = cy + dy; const wx = (gx + cells) % cells, wy = (gy + cells) % cells, k = wy * cells + wx;
        const ex = (gx + pts[2 * k]) * cs - x, ey = (gy + pts[2 * k + 1]) * cs - y; const d = ex * ex + ey * ey;
        if (d < f1) { f2 = f1; f1 = d; } else if (d < f2) f2 = d; }
      const v = mode === "edge" ? (Math.sqrt(f2) - Math.sqrt(f1)) / cs : Math.sqrt(f1) / cs;
      out[y * N + x] += (v - 0.5) * amp; } } }
function deposit(out, x, y, v) { const xi = ((Math.round(x) % N) + N) % N, yi = ((Math.round(y) % N) + N) % N; out[yi * N + xi] += v; }
function fibers(out, o) { const r = rng(o.seed);
  for (let f = 0; f < o.count; f++) { let x = r() * N, y = r() * N;
    let ang = (o.angle != null ? o.angle : r() * Math.PI) + (r() - 0.5) * (o.spread != null ? o.spread : Math.PI);
    const len = o.len * (0.5 + r()); const v = o.amp * (r() < (o.darkShare || 0) ? -1 : 1) * (0.5 + r() * 0.5);
    for (let s = 0; s < len; s++) { ang += (r() - 0.5) * (o.curl || 0.1); x += Math.cos(ang); y += Math.sin(ang); deposit(out, x, y, v); } } }
function specks(out, o) { const r = rng(o.seed);
  for (let k = 0; k < o.count; k++) { const cx = r() * N, cy = r() * N, rad = o.rmin + r() * (o.rmax - o.rmin), v = o.amp * (0.6 + r() * 0.4); const R = Math.ceil(rad);
    for (let dy = -R; dy <= R; dy++) for (let dx = -R; dx <= R; dx++) { const d = Math.sqrt(dx * dx + dy * dy) / rad; if (d < 1) deposit(out, cx + dx, cy + dy, v * (1 - d * d)); } } }
function stripes(out, period, amp, vertical, sharp) { for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) { let s = Math.sin(((vertical ? x : y) / period) * Math.PI * 2); if (sharp) s = Math.sign(s) * Math.pow(Math.abs(s), sharp); out[y * N + x] += s * amp; } }
function weave(out, period, amp) { for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) { const cx = Math.floor(x / period), cy = Math.floor(y / period); const u = (x % period) / period, v = (y % period) / period; const over = (cx + cy) % 2 === 0;
  const bump = over ? Math.sin(u * Math.PI) * (0.6 + 0.4 * Math.sin(v * Math.PI)) : Math.sin(v * Math.PI) * (0.6 + 0.4 * Math.sin(u * Math.PI)); out[y * N + x] += (bump - 0.5) * amp; } }
const RECIPES = {
  cotton:    h => { fbm(h, 64, 64, 3, 0.5, 1, 0.55); white(h, 0.55, 2); fbm(h, 8, 8, 3, 0.5, 3, 0.18); },
  vellum:    h => { fbm(h, 4, 4, 5, 0.55, 3, 0.32); fbm(h, 64, 64, 2, 0.5, 4, 0.4); white(h, 0.35, 5); },
  hotpress:  h => { fbm(h, 128, 128, 2, 0.5, 5, 0.45); white(h, 0.5, 6); fbm(h, 8, 8, 3, 0.5, 7, 0.12); },
  coldpress: h => { worley(h, 48, 7, 1.0, "f1"); fbm(h, 32, 32, 3, 0.55, 8, 0.35); white(h, 0.3, 9); },
  laid:      h => { stripes(h, 4, 0.42); stripes(h, 64, 0.22, true, 6); fbm(h, 64, 64, 2, 0.5, 10, 0.35); white(h, 0.3, 11); },
  washi:     h => { fbm(h, 32, 32, 3, 0.5, 11, 0.3); white(h, 0.3, 12); fibers(h, { seed: 12, count: 180, len: 200, amp: 0.6, curl: 0.1, darkShare: 0.2 }); },
  kraft:     h => { fbm(h, 16, 64, 3, 0.55, 13, 0.35); fibers(h, { seed: 14, count: 1600, len: 24, amp: 0.5, curl: 0.25, darkShare: 0.5 }); white(h, 0.35, 15); },
  recycled:  h => { fbm(h, 32, 32, 3, 0.55, 16, 0.35); white(h, 0.4, 19); specks(h, { seed: 17, count: 420, rmin: 0.6, rmax: 1.6, amp: -1.6 }); fibers(h, { seed: 18, count: 160, len: 28, amp: 0.7, darkShare: 0.6 }); },
  newsprint: h => { fbm(h, 64, 64, 2, 0.6, 19, 0.45); white(h, 0.7, 20); },
  parchment: h => { fbm(h, 2, 2, 5, 0.6, 21, 0.5); fbm(h, 64, 64, 2, 0.5, 22, 0.35); white(h, 0.3, 23); },
  linen:     h => { fbm(h, 4, 128, 3, 0.5, 23, 0.7); fbm(h, 128, 4, 3, 0.5, 24, 0.7); white(h, 0.25, 25); },
  canvas:    h => { weave(h, 8, 1); fbm(h, 32, 32, 3, 0.55, 26, 0.3); white(h, 0.2, 27); },
  silk:      h => { fbm(h, 1, 256, 2, 0.5, 28, 0.8); fbm(h, 4, 64, 3, 0.5, 29, 0.25); white(h, 0.15, 30); },
  felt:      h => { fbm(h, 64, 64, 2, 0.5, 30, 0.35); fibers(h, { seed: 31, count: 4000, len: 12, amp: 0.35, curl: 0.7, darkShare: 0.5 }); white(h, 0.25, 32); },
  leather:   h => { worley(h, 32, 32, 1.4, "edge"); fbm(h, 64, 64, 2, 0.5, 33, 0.3); white(h, 0.2, 34); },
  slate:     h => { fbm(h, 4, 16, 5, 0.55, 34, 0.45); fbm(h, 128, 128, 2, 0.5, 35, 0.4); white(h, 0.3, 36); },
  plaster:   h => { fbm(h, 8, 8, 4, 0.5, 36, 0.3); fbm(h, 64, 64, 2, 0.5, 37, 0.4); white(h, 0.3, 38); specks(h, { seed: 37, count: 700, rmin: 0.6, rmax: 2, amp: -1.0 }); },
  sand:      h => { worley(h, 128, 38, 0.8, "f1"); fbm(h, 8, 8, 3, 0.5, 39, 0.2); white(h, 0.45, 40); },
  film:      h => { white(h, 1, 41); },
  concrete:  h => { fbm(h, 4, 4, 4, 0.55, 42, 0.3); fbm(h, 64, 64, 2, 0.5, 45, 0.35); white(h, 0.45, 44); specks(h, { seed: 43, count: 300, rmin: 1, rmax: 2.6, amp: -1.1 }); }
};
function normalize(h) { let m = 0, s = 0; for (let k = 0; k < h.length; k++) m += h[k]; m /= h.length; for (let k = 0; k < h.length; k++) { const d = h[k] - m; s += d * d; } s = Math.sqrt(s / h.length) || 1; for (let k = 0; k < h.length; k++) h[k] = (h[k] - m) / s; }
function toRGBA(f, data, gain) { for (let k = 0, p = 0; k < f.length; k++, p += 4) { let v = f[k] * gain; if (v > 1) v = 1; else if (v < -1) v = -1; const c = v >= 0 ? 255 : 0; data[p] = c; data[p + 1] = c; data[p + 2] = c; data[p + 3] = Math.abs(v) * 255; } }
function rgba(f, gain) { const d = new Uint8ClampedArray(N * N * 4); toRGBA(f, d, gain); return d; }
function getTiles(key) {
  const h = new Float32Array(N * N); RECIPES[key](h); normalize(h);
  const e = new Float32Array(N * N);
  for (let y = 0; y < N; y++) { const ym = ((y - 1 + N) % N) * N, yp = ((y + 1) % N) * N;
    for (let x = 0; x < N; x++) { const xm = (x - 1 + N) % N, xp = (x + 1) % N;
      e[y * N + x] = (h[ym + xm] + 0.5 * h[ym + x] + 0.5 * h[y * N + xm]) - (h[yp + xp] + 0.5 * h[yp + x] + 0.5 * h[y * N + xp]); } }
  normalize(e);
  return { tone: rgba(h, 0.2), relief: rgba(e, 0.24) };
}
// Compact form for comparison: signed alpha per pixel.
function signedTile(d) { const o = new Array(N * N); for (let k = 0; k < N * N; k++) o[k] = d[4 * k] ? d[4 * k + 3] : -d[4 * k + 3]; return o; }
