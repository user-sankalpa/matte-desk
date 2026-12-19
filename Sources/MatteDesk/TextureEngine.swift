import Foundation

/// A 512×512 periodic tile. Each value is a signed alpha in -255...255:
/// negative = black grain, positive = white grain.
struct Tile: Equatable {
    var values: [Int16]
}

struct TilePair {
    let tone: Tile
    let relief: Tile
}

struct TextureInfo: Identifiable {
    enum Group: String, CaseIterable { case paper = "Paper", fabric = "Fabric", surface = "Surface" }
    let id: String
    let name: String
    let group: Group
    let build: (Canvas) -> Void
}

/// Scratch height field the recipes draw into. Arithmetic is Double and storage is Float,
/// which mirrors JavaScript's Float32Array behaviour exactly.
final class Canvas {
    static let n = 512
    let p: UnsafeMutablePointer<Float>
    private let N = Canvas.n
    var count: Int { N * N }

    init() {
        p = .allocate(capacity: Canvas.n * Canvas.n)
        p.initialize(repeating: 0, count: Canvas.n * Canvas.n)
    }
    deinit { p.deallocate() }

    // MARK: Random numbers

    @inline(__always)
    static func hash(_ i: Int32, _ j: Int32, _ seed: Int32) -> Double {
        var h = (i &* 374761393) &+ (j &* 668265263) &+ (seed &* 1442695041)
        h = (h ^ Int32(bitPattern: UInt32(bitPattern: h) >> 13)) &* 1274126177
        h ^= Int32(bitPattern: UInt32(bitPattern: h) >> 16)
        return Double(UInt32(bitPattern: h)) / 4294967296
    }

    struct RNG {
        private var s: UInt32
        init(_ seed: Int) { s = seed == 0 ? 1 : UInt32(truncatingIfNeeded: seed) }
        @inline(__always)
        mutating func next() -> Double {
            s = s &+ 0x6d2b79f5
            var t = (s ^ (s >> 15)) &* (1 | s)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4294967296
        }
    }

    @inline(__always)
    private static func smooth(_ t: Double) -> Double { t * t * t * (t * (t * 6 - 15) + 10) }

    // MARK: Generators

    /// Tileable gradient (Perlin) noise with px × py lattice cells across the tile.
    private func valueLayer(_ pxIn: Int, _ pyIn: Int, _ seed: Int, _ amp: Double, _ ridged: Bool) {
        let px = max(1, min(N, pxIn)), py = max(1, min(N, pyIn))
        var gx = [Float](repeating: 0, count: px * py), gy = gx
        for j in 0..<py {
            for i in 0..<px {
                let a = Canvas.hash(Int32(i), Int32(j), Int32(seed)) * Double.pi * 2
                gx[j * px + i] = Float(cos(a)); gy[j * px + i] = Float(sin(a))
            }
        }
        let cw = Double(N) / Double(px), ch = Double(N) / Double(py)
        var xi0 = [Int](repeating: 0, count: N), xi1 = xi0
        var xf = [Float](repeating: 0, count: N), xt = xf
        for x in 0..<N {
            let f = Double(x) / cw, fl = f.rounded(.down), i = Int(fl)
            xi0[x] = i % px; xi1[x] = (i + 1) % px
            xf[x] = Float(f - fl); xt[x] = Float(Canvas.smooth(f - fl))
        }
        gx.withUnsafeBufferPointer { gx in gy.withUnsafeBufferPointer { gy in
        xi0.withUnsafeBufferPointer { xi0 in xi1.withUnsafeBufferPointer { xi1 in
        xf.withUnsafeBufferPointer { xf in xt.withUnsafeBufferPointer { xt in
            for y in 0..<N {
                let f = Double(y) / ch, fl = f.rounded(.down), j = Int(fl)
                let fy = f - fl, ty = Canvas.smooth(fy)
                let r0 = (j % py) * px, r1 = ((j + 1) % py) * px
                let row = p + y * N
                for x in 0..<N {
                    let fx = Double(xf[x]), t = Double(xt[x])
                    let k00 = r0 + xi0[x], k10 = r0 + xi1[x], k01 = r1 + xi0[x], k11 = r1 + xi1[x]
                    let n00 = Double(gx[k00]) * fx + Double(gy[k00]) * fy
                    let n10 = Double(gx[k10]) * (fx - 1) + Double(gy[k10]) * fy
                    let n01 = Double(gx[k01]) * fx + Double(gy[k01]) * (fy - 1)
                    let n11 = Double(gx[k11]) * (fx - 1) + Double(gy[k11]) * (fy - 1)
                    let top = n00 + (n10 - n00) * t, bot = n01 + (n11 - n01) * t
                    var v = (top + (bot - top) * ty) * 1.4
                    if ridged { v = 1 - abs(v) * 2 }
                    row[x] = Float(Double(row[x]) + v * amp)
                }
            }
        }}}}}}
    }

    func fbm(_ px0: Int, _ py0: Int, _ octaves: Int, _ gain: Double, _ seed: Int, _ amp: Double, ridged: Bool = false) {
        var px = px0, py = py0, a = amp
        for o in 0..<octaves {
            valueLayer(px, py, seed + o * 101, a, ridged)
            px *= 2; py *= 2; a *= gain
            if px > N && py > N { break }
        }
    }

    func white(_ amp: Double, _ seed: Int) {
        var r = RNG(seed)
        for k in 0..<count {
            let a = r.next(), b = r.next()
            p[k] = Float(Double(p[k]) + (a + b - 1) * amp)
        }
    }

    enum WorleyMode { case f1, edge }

    func worley(_ cells: Int, _ seed: Int, _ amp: Double, _ mode: WorleyMode) {
        var r = RNG(seed)
        let cs = Double(N) / Double(cells)
        var pts = [Float](repeating: 0, count: cells * cells * 2)
        for k in 0..<(cells * cells * 2) { pts[k] = Float(r.next()) }
        pts.withUnsafeBufferPointer { pts in
            for y in 0..<N {
                let cy = Int((Double(y) / cs).rounded(.down))
                for x in 0..<N {
                    let cx = Int((Double(x) / cs).rounded(.down))
                    var f1 = 1e9, f2 = 1e9
                    for dy in -1...1 {
                        for dx in -1...1 {
                            let gx = cx + dx, gy = cy + dy
                            let wx = (gx + cells) % cells, wy = (gy + cells) % cells, k = wy * cells + wx
                            let ex = (Double(gx) + Double(pts[2 * k])) * cs - Double(x)
                            let ey = (Double(gy) + Double(pts[2 * k + 1])) * cs - Double(y)
                            let d = ex * ex + ey * ey
                            if d < f1 { f2 = f1; f1 = d } else if d < f2 { f2 = d }
                        }
                    }
                    let v = mode == .edge ? (f2.squareRoot() - f1.squareRoot()) / cs : f1.squareRoot() / cs
                    p[y * N + x] = Float(Double(p[y * N + x]) + (v - 0.5) * amp)
                }
            }
        }
    }

    @inline(__always)
    private func deposit(_ x: Double, _ y: Double, _ v: Double) {
        // JavaScript's Math.round rounds halves up. The mask is a floor-mod by 512.
        let xi = Int((x + 0.5).rounded(.down)) & (N - 1)
        let yi = Int((y + 0.5).rounded(.down)) & (N - 1)
        p[yi * N + xi] = Float(Double(p[yi * N + xi]) + v)
    }

    func fibers(seed: Int, count: Int, len lenBase: Double, amp: Double, curl: Double = 0.1, darkShare: Double = 0) {
        var r = RNG(seed)
        for _ in 0..<count {
            var x = r.next() * Double(N), y = r.next() * Double(N)
            let base = r.next() * Double.pi
            var ang = base + (r.next() - 0.5) * Double.pi
            let len = lenBase * (0.5 + r.next())
            let sign: Double = r.next() < darkShare ? -1 : 1
            let v = amp * sign * (0.5 + r.next() * 0.5)
            var s = 0.0
            while s < len {
                ang += (r.next() - 0.5) * curl
                x += cos(ang); y += sin(ang)
                deposit(x, y, v)
                s += 1
            }
        }
    }

    func specks(seed: Int, count: Int, rmin: Double, rmax: Double, amp: Double) {
        var r = RNG(seed)
        for _ in 0..<count {
            let cx = r.next() * Double(N), cy = r.next() * Double(N)
            let rad = rmin + r.next() * (rmax - rmin)
            let v = amp * (0.6 + r.next() * 0.4)
            let R = Int(rad.rounded(.up))
            for dy in -R...R {
                for dx in -R...R {
                    let d = Double(dx * dx + dy * dy).squareRoot() / rad
                    if d < 1 { deposit(cx + Double(dx), cy + Double(dy), v * (1 - d * d)) }
                }
            }
        }
    }

    func stripes(_ period: Double, _ amp: Double, vertical: Bool = false, sharp: Double = 0) {
        let line = (0..<N).map { i -> Double in
            var s = sin((Double(i) / period) * Double.pi * 2)
            if sharp != 0 { s = (s > 0 ? 1 : s < 0 ? -1 : 0) * pow(abs(s), sharp) }
            return s * amp
        }
        for y in 0..<N { for x in 0..<N { p[y * N + x] = Float(Double(p[y * N + x]) + line[vertical ? x : y]) } }
    }

    func weave(_ period: Int, _ amp: Double) {
        for y in 0..<N {
            for x in 0..<N {
                let u = Double(x % period) / Double(period), v = Double(y % period) / Double(period)
                let su = sin(u * Double.pi), sv = sin(v * Double.pi)
                let over = (x / period + y / period) % 2 == 0
                let bump = over ? su * (0.6 + 0.4 * sv) : sv * (0.6 + 0.4 * su)
                p[y * N + x] = Float(Double(p[y * N + x]) + (bump - 0.5) * amp)
            }
        }
    }

    // MARK: Finishing

    func normalize() {
        var m = 0.0, s = 0.0
        for k in 0..<count { m += Double(p[k]) }
        m /= Double(count)
        for k in 0..<count { let d = Double(p[k]) - m; s += d * d }
        s = (s / Double(count)).squareRoot()
        if s == 0 { s = 1 }
        for k in 0..<count { p[k] = Float((Double(p[k]) - m) / s) }
    }

    /// Emboss lit from the top-left. Wraps at the edges, so the result stays periodic.
    func relief() -> Canvas {
        let e = Canvas()
        for y in 0..<N {
            let ym = ((y - 1 + N) % N) * N, yp = ((y + 1) % N) * N, y0 = y * N
            for x in 0..<N {
                let xm = (x - 1 + N) % N, xp = (x + 1) % N
                let lit = Double(p[ym + xm]) + 0.5 * Double(p[ym + x]) + 0.5 * Double(p[y0 + xm])
                let shade = Double(p[yp + xp]) + 0.5 * Double(p[yp + x]) + 0.5 * Double(p[y0 + xp])
                e.p[y0 + x] = Float(lit - shade)
            }
        }
        e.normalize()
        return e
    }

    func tile(gain: Double) -> Tile {
        Tile(values: [Int16](unsafeUninitializedCapacity: count) { buf, n in
            for k in 0..<count {
                let v = max(-1, min(1, Double(p[k]) * gain))
                // Ties-to-even matches Uint8ClampedArray.
                buf[k] = Int16((v * 255).rounded(.toNearestOrEven))
            }
            n = count
        })
    }
}

enum TextureEngine {
    static let toneGain = 0.2
    static let reliefGain = 0.24

    static func generate(_ info: TextureInfo) -> TilePair {
        let h = Canvas()
        info.build(h)
        h.normalize()
        return TilePair(tone: h.tile(gain: toneGain), relief: h.relief().tile(gain: reliefGain))
    }

    static func info(_ id: String) -> TextureInfo { byID[id] ?? all[0] }
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static let all: [TextureInfo] = [
        .init(id: "cotton", name: "Cotton", group: .paper) { h in
            h.fbm(64, 64, 3, 0.5, 1, 0.55); h.white(0.55, 2); h.fbm(8, 8, 3, 0.5, 3, 0.18) },
        .init(id: "vellum", name: "Vellum", group: .paper) { h in
            h.fbm(4, 4, 5, 0.55, 3, 0.32); h.fbm(64, 64, 2, 0.5, 4, 0.4); h.white(0.35, 5) },
        .init(id: "hotpress", name: "Hot press", group: .paper) { h in
            h.fbm(128, 128, 2, 0.5, 5, 0.45); h.white(0.5, 6); h.fbm(8, 8, 3, 0.5, 7, 0.12) },
        .init(id: "coldpress", name: "Cold press", group: .paper) { h in
            h.worley(48, 7, 1.0, .f1); h.fbm(32, 32, 3, 0.55, 8, 0.35); h.white(0.3, 9) },
        .init(id: "laid", name: "Laid", group: .paper) { h in
            h.stripes(4, 0.42); h.stripes(64, 0.22, vertical: true, sharp: 6)
            h.fbm(64, 64, 2, 0.5, 10, 0.35); h.white(0.3, 11) },
        .init(id: "washi", name: "Washi", group: .paper) { h in
            h.fbm(32, 32, 3, 0.5, 11, 0.3); h.white(0.3, 12)
            h.fibers(seed: 12, count: 180, len: 200, amp: 0.6, curl: 0.1, darkShare: 0.2) },
        .init(id: "kraft", name: "Kraft", group: .paper) { h in
            h.fbm(16, 64, 3, 0.55, 13, 0.35)
            h.fibers(seed: 14, count: 1600, len: 24, amp: 0.5, curl: 0.25, darkShare: 0.5); h.white(0.35, 15) },
        .init(id: "recycled", name: "Recycled", group: .paper) { h in
            h.fbm(32, 32, 3, 0.55, 16, 0.35); h.white(0.4, 19)
            h.specks(seed: 17, count: 420, rmin: 0.6, rmax: 1.6, amp: -1.6)
            h.fibers(seed: 18, count: 160, len: 28, amp: 0.7, darkShare: 0.6) },
        .init(id: "newsprint", name: "Newsprint", group: .paper) { h in
            h.fbm(64, 64, 2, 0.6, 19, 0.45); h.white(0.7, 20) },
        .init(id: "parchment", name: "Parchment", group: .paper) { h in
            h.fbm(2, 2, 5, 0.6, 21, 0.5); h.fbm(64, 64, 2, 0.5, 22, 0.35); h.white(0.3, 23) },
        .init(id: "linen", name: "Linen", group: .fabric) { h in
            h.fbm(4, 128, 3, 0.5, 23, 0.7); h.fbm(128, 4, 3, 0.5, 24, 0.7); h.white(0.25, 25) },
        .init(id: "canvas", name: "Canvas", group: .fabric) { h in
            h.weave(8, 1); h.fbm(32, 32, 3, 0.55, 26, 0.3); h.white(0.2, 27) },
        .init(id: "silk", name: "Silk", group: .fabric) { h in
            h.fbm(1, 256, 2, 0.5, 28, 0.8); h.fbm(4, 64, 3, 0.5, 29, 0.25); h.white(0.15, 30) },
        .init(id: "felt", name: "Felt", group: .fabric) { h in
            h.fbm(64, 64, 2, 0.5, 30, 0.35)
            h.fibers(seed: 31, count: 4000, len: 12, amp: 0.35, curl: 0.7, darkShare: 0.5); h.white(0.25, 32) },
        .init(id: "leather", name: "Leather", group: .surface) { h in
            h.worley(32, 32, 1.4, .edge); h.fbm(64, 64, 2, 0.5, 33, 0.3); h.white(0.2, 34) },
        .init(id: "slate", name: "Slate", group: .surface) { h in
            h.fbm(4, 16, 5, 0.55, 34, 0.45); h.fbm(128, 128, 2, 0.5, 35, 0.4); h.white(0.3, 36) },
        .init(id: "plaster", name: "Plaster", group: .surface) { h in
            h.fbm(8, 8, 4, 0.5, 36, 0.3); h.fbm(64, 64, 2, 0.5, 37, 0.4); h.white(0.3, 38)
            h.specks(seed: 37, count: 700, rmin: 0.6, rmax: 2, amp: -1.0) },
        .init(id: "sand", name: "Sandstone", group: .surface) { h in
            h.worley(128, 38, 0.8, .f1); h.fbm(8, 8, 3, 0.5, 39, 0.2); h.white(0.45, 40) },
        .init(id: "film", name: "Film grain", group: .surface) { h in
            h.white(1, 41) },
        .init(id: "concrete", name: "Concrete", group: .surface) { h in
            h.fbm(4, 4, 4, 0.55, 42, 0.3); h.fbm(64, 64, 2, 0.5, 45, 0.35); h.white(0.45, 44)
            h.specks(seed: 43, count: 300, rmin: 1, rmax: 2.6, amp: -1.1) },
    ]
}
