#!/bin/zsh
# Compares every Swift tile with the JavaScript engine, pixel by pixel, using the jsc shell built into macOS.
set -euo pipefail
cd "${0:A:h}/.."
JSC=/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc
OUT=$(mktemp -d); trap 'rm -rf "$OUT"' EXIT
.build/release/MatteDesk --dump-tiles "$OUT"
cat > "$OUT/compare.js" <<'JS'
let bad = 0;
for (const key of Object.keys(RECIPES)) {
  const t = getTiles(key);
  for (const kind of ["tone", "relief"]) {
    const js = signedTile(t[kind]), sw = new Int16Array(read(`${arguments[0]}/${key}-${kind}.i16`, "binary").buffer);
    if (sw.length !== js.length || !sw.some(v => v !== 0)) throw new Error(`${key} ${kind}: bad dump (${sw.length} values)`);
    let diff = 0, max = 0;
    for (let k = 0; k < js.length; k++) { const d = Math.abs(js[k] - sw[k]); if (d) { diff++; max = Math.max(max, d); } }
    if (max > 1 || diff > 26) bad++; // allow one level of rounding on 0.01% of pixels
    print(`${key} ${kind}: ${diff} of ${js.length} pixels differ, max ${max}`);
  }
}
print(bad ? `${bad} TILES DIFFER` : "PORT MATCHES");
JS
"$JSC" reference/engine.js "$OUT/compare.js" -- "$OUT" | tee "$OUT/log"
grep -q "PORT MATCHES" "$OUT/log"
