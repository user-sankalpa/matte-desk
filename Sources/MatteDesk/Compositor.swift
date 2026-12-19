import CoreGraphics
import Foundation
import SwiftUI

/// Draws the same layer stack as the live overlay into a bitmap. Used for thumbnails and the
/// contact sheet, so what they show is what the screen shows.
enum Compositor {
    /// The whole stack as one transparent image, so a settled overlay costs a single blend.
    static func flatten(_ a: Appearance, dark: Bool, images: RenderedTexture, size: CGSize, colorSpace: CGColorSpace) -> CGImage? {
        let w = images.tone.width, h = images.tone.height
        // Blend in half floats and round once at the end. Rounding after each of five faint
        // layers would shift the overall brightness.
        guard let ctx = deepBitmap(width: w, height: h, colorSpace: colorSpace),
              let out = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: CGFloat(w) / size.width, y: CGFloat(h) / size.height)
        draw(a, dark: dark, images: images, in: CGRect(origin: .zero, size: size), ctx: ctx, boost: 1)
        guard let deep = ctx.makeImage() else { return nil }
        out.setBlendMode(.copy)
        out.interpolationQuality = .none
        out.draw(deep, in: CGRect(x: 0, y: 0, width: w, height: h))
        return out.makeImage()
    }

    static func deepBitmap(width: Int, height: Int, colorSpace: CGColorSpace) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 16, bytesPerRow: 0, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue | CGBitmapInfo.floatComponents.rawValue)
    }

    static func draw(_ a: Appearance, dark: Bool, in rect: CGRect, scale: CGFloat, ctx: CGContext, boost: Double = 1) {
        let w = Int(rect.width * scale), h = Int(rect.height * scale)
        let tiles = TextureStore.shared.tiles(a.texture), space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let tone = TextureRenderer.render(tiles.tone, width: w, height: h, pixelsPerTexel: scale * a.grain / 100, colorSpace: space),
              let relief = TextureRenderer.render(tiles.relief, width: w, height: h, pixelsPerTexel: scale * a.grain / 100, colorSpace: space) else { return }
        draw(a, dark: dark, images: RenderedTexture(tone: tone, relief: relief), in: rect, ctx: ctx, boost: boost)
    }

    private static func draw(_ a: Appearance, dark: Bool, images: RenderedTexture, in rect: CGRect, ctx: CGContext, boost: Double) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)
        if let tint = a.tintColor {
            ctx.setFillColor(tint.cg(a.tintOpacity))
            ctx.fill(rect)
        }
        ctx.interpolationQuality = .none
        for (image, opacity) in [(images.tone, a.toneOpacity(dark: dark)), (images.relief, a.reliefOpacity(dark: dark))] where opacity > 0 {
            ctx.saveGState()
            ctx.setAlpha(min(1, opacity * boost))
            ctx.draw(image, in: rect)
            ctx.restoreGState()
        }
        gradient(Gradients.lampStops, a.warmth / 100, CGPoint(x: 0, y: 1), 2.0.squareRoot(), rect, ctx)
        gradient(Gradients.vignetteStops, a.vignette / 100, CGPoint(x: 0.5, y: 0.5), 0.5.squareRoot(), rect, ctx)
    }

    private static func gradient(_ stops: [(CGFloat, CGColor)], _ opacity: Double, _ center: CGPoint, _ radius: CGFloat,
                                 _ rect: CGRect, _ ctx: CGContext) {
        guard opacity > 0, let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray,
                                              locations: stops.map(\.0)) else { return }
        ctx.saveGState()
        ctx.setAlpha(opacity)
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width, y: rect.height)
        ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    static func bitmap(width: Int, height: Int, scale: CGFloat) -> CGContext {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        return ctx
    }

    /// A small sheet of paper. Contrast is raised because a thumbnail is too small to show
    /// grain at its real, subtle strength.
    static func thumbnail(_ a: Appearance, size: CGSize) -> CGImage? {
        let ctx = bitmap(width: Int(size.width * 2), height: Int(size.height * 2), scale: 2)
        let rect = CGRect(origin: .zero, size: size)
        ctx.setFillColor(RGB(0xf6efe2).cg())
        ctx.fill(rect)
        var shown = a
        shown.tintStrength = min(100, a.tintStrength * 3)
        draw(shown, dark: false, in: rect, scale: 2, ctx: ctx, boost: 2.2)
        return ctx.makeImage()
    }
}

/// Thumbnails for every texture and look, built once in the background at launch.
@MainActor
final class Thumbnails: ObservableObject {
    static let lookSize = CGSize(width: 164, height: 78)
    static let textureSize = CGSize(width: 76, height: 58)
    @Published private(set) var images: [String: CGImage] = [:]

    func load() async {
        let jobs = Look.all.map { ("look-" + $0.id, $0.appearance, Self.lookSize) }
            + TextureEngine.all.map { info -> (String, Appearance, CGSize) in
                var a = Appearance()
                a.texture = info.id
                a.intensity = 40
                return (info.id, a, Self.textureSize)
            }
        for (key, appearance, size) in jobs where images[key] == nil {
            images[key] = await Task.detached(priority: .utility) { Compositor.thumbnail(appearance, size: size) }.value
        }
    }
}
