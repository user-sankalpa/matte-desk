import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Resamples a periodic tile straight onto a full-screen bitmap.
///
/// Every output pixel samples the tile with wrapped (modulo) coordinates, so there is no tile
/// edge anywhere in the output and no seam is possible, even at fractional scales where the
/// tile period is not a whole number of pixels.
enum TextureRenderer {
    private struct Kernel {
        let taps: Int
        let index: [Int32]   // count * taps, already wrapped into 0..<512
        let weight: [Float]  // count * taps, normalised
    }

    /// Catmull-Rom weights, widened when minifying so fine patterns don't alias.
    private static func kernel(count: Int, texelsPerPixel step: Double) -> Kernel {
        let n = Canvas.n, widen = max(1, step), radius = 2 * widen
        let taps = Int(radius.rounded(.up)) * 2
        var index = [Int32](repeating: 0, count: count * taps)
        var weight = [Float](repeating: 0, count: count * taps)
        for i in 0..<count {
            let center = (Double(i) + 0.5) * step - 0.5
            let first = Int(center.rounded(.down)) - taps / 2 + 1
            var w = [Double](repeating: 0, count: taps), sum = 0.0
            for t in 0..<taps {
                let x = abs(Double(first + t) - center) / widen
                w[t] = x < 1 ? 1.5 * x * x * x - 2.5 * x * x + 1
                     : x < 2 ? -0.5 * x * x * x + 2.5 * x * x - 4 * x + 2 : 0
                sum += w[t]
            }
            for t in 0..<taps {
                index[i * taps + t] = Int32((first + t) & (n - 1))
                weight[i * taps + t] = Float(w[t] / sum)
            }
        }
        return Kernel(taps: taps, index: index, weight: weight)
    }

    /// `pixelsPerTexel` is backingScaleFactor * grain / 100.
    static func render(_ tile: Tile, width: Int, height: Int, pixelsPerTexel: Double,
                       colorSpace: CGColorSpace) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let n = Canvas.n
        let kx = kernel(count: width, texelsPerPixel: 1 / pixelsPerTexel)
        let ky = kernel(count: height, texelsPerPixel: 1 / pixelsPerTexel)

        // White and black coverage are resampled separately: together they are the
        // premultiplied colour (white) and alpha (white + black) channels.
        let white = UnsafeMutablePointer<Float>.allocate(capacity: n * width)
        let black = UnsafeMutablePointer<Float>.allocate(capacity: n * width)
        defer { white.deallocate(); black.deallocate() }
        let pixels = UnsafeMutablePointer<UInt32>.allocate(capacity: width * height)

        tile.values.withUnsafeBufferPointer { src in
        kx.index.withUnsafeBufferPointer { ix in kx.weight.withUnsafeBufferPointer { wx in
            let taps = kx.taps, chunk = 32
            DispatchQueue.concurrentPerform(iterations: n / chunk) { c in
                for y in (c * chunk)..<((c + 1) * chunk) {
                    let s = src.baseAddress! + y * n
                    withUnsafeTemporaryAllocation(of: SIMD2<Float>.self, capacity: n) { pair in
                        // The sign of the sample (not of the weight) picks the channel.
                        for x in 0..<n { pair[x] = SIMD2(Float(max(s[x], 0)), Float(max(0 &- s[x], 0))) }
                        for x in 0..<width {
                            var sum = SIMD2<Float>()
                            for t in (x &* taps)..<((x &+ 1) &* taps) { sum += pair[Int(ix[t])] * wx[t] }
                            white[y &* width &+ x] = sum.x
                            black[y &* width &+ x] = sum.y
                        }
                    }
                }
            }
        }}}

        ky.index.withUnsafeBufferPointer { iy in ky.weight.withUnsafeBufferPointer { wy in
            let taps = ky.taps, chunk = 32
            DispatchQueue.concurrentPerform(iterations: (height + chunk - 1) / chunk) { c in
                let w = UnsafeMutablePointer<Float>.allocate(capacity: width)
                let b = UnsafeMutablePointer<Float>.allocate(capacity: width)
                let ints = UnsafeMutablePointer<UInt32>.allocate(capacity: width)
                defer { w.deallocate(); b.deallocate(); ints.deallocate() }
                let n = vDSP_Length(width)
                var zero: Float = 0, top: Float = 255
                for y in (c * chunk)..<min(height, (c + 1) * chunk) {
                    blend(white, iy.baseAddress! + y * taps, wy.baseAddress! + y * taps, taps, w, width)
                    blend(black, iy.baseAddress! + y * taps, wy.baseAddress! + y * taps, taps, b, width)
                    vDSP_vclip(w, 1, &zero, &top, w, 1, n)
                    vDSP_vclip(b, 1, &zero, &top, b, 1, n)
                    vDSP_vadd(b, 1, w, 1, b, 1, n)          // alpha = white + black
                    vDSP_vclip(b, 1, &zero, &top, b, 1, n)
                    let out = pixels + y * width
                    vDSP_vfixru32(w, 1, out, 1, n)
                    vDSP_vfixru32(b, 1, ints, 1, n)
                    for x in 0..<width { out[x] = (out[x] &* 0x010101) | (ints[x] &<< 24) }
                }
            }
        }}

        return image(adopting: pixels, width: width, height: height, colorSpace: colorSpace)
    }

    /// One output row: the weighted sum of `taps` source rows.
    @inline(__always)
    private static func blend(_ rows: UnsafeMutablePointer<Float>, _ index: UnsafePointer<Int32>, _ weight: UnsafePointer<Float>,
                              _ taps: Int, _ out: UnsafeMutablePointer<Float>, _ width: Int) {
        let n = vDSP_Length(width)
        for t in stride(from: 0, to: taps, by: 2) { // taps is always even
            var k0 = weight[t], k1 = weight[t + 1]
            let r0 = rows + Int(index[t]) * width, r1 = rows + Int(index[t + 1]) * width
            if t == 0 {
                vDSP_vsmsma(r0, 1, &k0, r1, 1, &k1, out, 1, n)
            } else {
                vDSP_vsma(r0, 1, &k0, out, 1, out, 1, n)
                vDSP_vsma(r1, 1, &k1, out, 1, out, 1, n)
            }
        }
    }

    private static let bgra = CGBitmapInfo(rawValue:
        CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)

    private static func image(adopting p: UnsafeMutablePointer<UInt32>, width: Int, height: Int,
                              colorSpace: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(dataInfo: nil, data: p, size: width * height * 4,
                                            releaseData: { _, data, _ in data.deallocate() })
        else { p.deallocate(); return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bgra,
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: PNG cache format

    static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    /// The raw tile as an image. Pure black or white at any alpha survives PNG losslessly.
    static func image(of tile: Tile) -> CGImage? {
        let n = Canvas.n
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n * n)
        for k in 0..<(n * n) {
            let v = tile.values[k], a = UInt32(abs(Int32(v))), c = v > 0 ? a : 0
            p[k] = a << 24 | c << 16 | c << 8 | c
        }
        return image(adopting: p, width: n, height: n, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    static func readTile(_ url: URL) -> Tile? {
        let n = Canvas.n
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == n, img.height == n,
              let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bgra.rawValue)
        else { return nil }
        ctx.setBlendMode(.copy)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let data = ctx.data else { return nil }
        let p = data.bindMemory(to: UInt32.self, capacity: n * n)
        return Tile(values: (0..<(n * n)).map { k in
            let a = Int16(p[k] >> 24)
            return p[k] & 0xff > 0 ? a : -a
        })
    }
}

/// Thread-safe tile source: memory, then ~/Library/Caches/MatteDesk, then the generator.
final class TextureStore: @unchecked Sendable {
    static let shared = TextureStore()

    private let lock = NSLock()
    private var memory: [String: TilePair] = [:]
    private let version = "v1"
    let directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MatteDesk", isDirectory: true)

    /// Call off the main thread: the first request may generate the texture.
    func tiles(_ id: String) -> TilePair {
        if let hit = lock.withLock({ memory[id] }) { return hit }
        let toneURL = url(id, "tone"), reliefURL = url(id, "relief")
        let pair: TilePair
        if let tone = TextureRenderer.readTile(toneURL), let relief = TextureRenderer.readTile(reliefURL) {
            pair = TilePair(tone: tone, relief: relief)
        } else {
            pair = TextureEngine.generate(TextureEngine.info(id))
            DispatchQueue.global(qos: .utility).async { self.save(pair, toneURL, reliefURL) }
        }
        lock.withLock { memory[id] = pair }
        return pair
    }

    private func url(_ id: String, _ kind: String) -> URL {
        directory.appendingPathComponent("\(version)-\(id)-\(kind).png")
    }

    private func save(_ pair: TilePair, _ toneURL: URL, _ reliefURL: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (tile, dest) in [(pair.tone, toneURL), (pair.relief, reliefURL)] {
            // Write beside the target then rename, so a reader never sees half a file.
            let tmp = directory.appendingPathComponent(UUID().uuidString + ".tmp")
            guard let img = TextureRenderer.image(of: tile), TextureRenderer.writePNG(img, to: tmp) else { continue }
            if rename(tmp.path, dest.path) != 0 { try? FileManager.default.removeItem(at: tmp) }
        }
    }
}
