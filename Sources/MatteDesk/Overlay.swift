import AppKit
import os

let log = Logger(subsystem: "com.local.mattedesk", category: "overlay")

/// A window that can never take focus, never catches a click, and covers the whole screen.
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        setAccessibilityElement(false)
        setFrame(frame, display: false)
    }
}

/// One screen's overlay. While settings change it shows five live layers, where most sliders only
/// move an opacity. Once they settle it shows one flattened image instead, because the GPU has to
/// blend every visible layer again whenever anything underneath moves.
@MainActor
private final class ScreenOverlay {
    struct Geometry: Equatable { let id: CGDirectDisplayID; let frame: NSRect; let scale: CGFloat }

    let geometry: Geometry
    let colorSpace: CGColorSpace
    let panel: OverlayPanel
    let root = CALayer()
    private let live = CALayer(), flat = CALayer()
    private(set) var images: RenderedTexture?
    private(set) var isFlat = false
    private let tint = CALayer(), tone = CALayer(), relief = CALayer()
    private let lamp = Gradients.lamp(), vignette = Gradients.vignette()
    private(set) var shown = false

    var pixelSize: (Int, Int) {
        (Int((geometry.frame.width * geometry.scale).rounded()), Int((geometry.frame.height * geometry.scale).rounded()))
    }

    init(_ geometry: Geometry, colorSpace: CGColorSpace) {
        self.geometry = geometry
        self.colorSpace = colorSpace
        panel = OverlayPanel(frame: geometry.frame)
        let bounds = CGRect(origin: .zero, size: geometry.frame.size)
        let view = NSView(frame: bounds)
        view.layer = CALayer()
        view.wantsLayer = true
        panel.contentView = view
        root.frame = bounds
        root.opacity = 0
        for layer in [tint, tone, relief, lamp, vignette] as [CALayer] {
            layer.frame = bounds
            layer.contentsScale = geometry.scale
            live.addSublayer(layer)
        }
        for layer in [live, flat] {
            layer.frame = bounds
            layer.contentsScale = geometry.scale
            root.addSublayer(layer)
        }
        flat.isHidden = true
        view.layer?.addSublayer(root)
    }

    func apply(_ a: Appearance, dark: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let c = a.tintColor { tint.backgroundColor = c.cg() }
        set(tint, a.tintOpacity)
        set(tone, a.toneOpacity(dark: dark))
        set(relief, a.reliefOpacity(dark: dark))
        set(lamp, a.warmth / 100)
        set(vignette, a.vignette / 100)
        CATransaction.commit()
    }

    /// Pass nil to go back to the live layers.
    func setFlat(_ image: CGImage?) {
        guard image != nil || isFlat else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        isFlat = image != nil
        flat.contents = image
        flat.isHidden = !isFlat
        live.isHidden = isFlat
        CATransaction.commit()
    }

    /// How the flattened image differs from the live layers over mid-gray, in 0...255 levels: the
    /// worst single pixel (rounding), and the worst average over a 64 px square. The second one
    /// is what the eye would see as a jump when a slider is released.
    func flatError(_ a: Appearance, dark: Bool) -> (pixel: Int, area: Double)? {
        guard let images, let image = Compositor.flatten(a, dark: dark, images: images, size: geometry.frame.size, colorSpace: colorSpace) else { return nil }
        func pixels(_ draw: (CGContext) -> Void) -> Data {
            let (w, h) = pixelSize
            let full = CGRect(x: 0, y: 0, width: w, height: h)
            let deep = Compositor.deepBitmap(width: w, height: h, colorSpace: colorSpace)! // like the GPU, no rounding per layer
            deep.setFillColor(CGColor(gray: 0.5, alpha: 1)); deep.fill(full)
            deep.scaleBy(x: geometry.scale, y: geometry.scale)
            draw(deep)
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.draw(deep.makeImage()!, in: full)
            return Data(bytes: ctx.data!, count: w * h * 4)
        }
        let wasHidden = live.isHidden
        live.isHidden = false
        let a = pixels { live.render(in: $0) }, b = pixels { $0.draw(image, in: CGRect(origin: .zero, size: geometry.frame.size)) }
        live.isHidden = wasHidden
        let (w, h) = pixelSize, side = 64
        return a.withUnsafeBytes { a in b.withUnsafeBytes { b in
            var pixel = 0, area = 0.0
            for by in 0..<(h / side) { for bx in 0..<(w / side) { for c in 0..<3 {
                var sum = 0
                for y in 0..<side {
                    var k = ((by * side + y) * w + bx * side) * 4 + c
                    for _ in 0..<side { let d = Int(a[k]) - Int(b[k]); sum += d; pixel = max(pixel, abs(d)); k += 4 }
                }
                area = max(area, abs(Double(sum)) / Double(side * side))
            } } }
            return (pixel, area)
        } }
    }

    private func set(_ layer: CALayer, _ opacity: Double) {
        layer.opacity = Float(opacity)
        layer.isHidden = opacity <= 0
    }

    func setImages(_ images: RenderedTexture, crossfade: Bool) {
        self.images = images
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, image) in [(tone, images.tone), (relief, images.relief)] {
            if crossfade, layer.contents != nil {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.22
                layer.add(fade, forKey: "texture")
            }
            layer.contents = image
        }
        CATransaction.commit()
    }

    func setShown(_ show: Bool) {
        guard show != shown else { return }
        shown = show
        if show { panel.orderFrontRegardless(); FixedSpace.shared?.hold([panel]) }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        // Once faded out, take the panel off screen so it costs nothing at all.
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                if let self, !self.shown { self.panel.orderOut(nil) }
            }
        }
        root.opacity = show ? 1 : 0
        CATransaction.commit()
    }

    func close() { shown = false; panel.orderOut(nil); panel.close() }
}

struct RenderedTexture: @unchecked Sendable { let tone, relief: CGImage }

/// Lamp and vignette colours scale linearly with their slider, so the gradients are fixed and
/// the slider only drives layer opacity.
enum Gradients {
    static let lampStops: [(CGFloat, CGColor)] = [
        (0, CGColor(srgbRed: 1, green: 184 / 255, blue: 108 / 255, alpha: 0.26)),
        (0.45, CGColor(srgbRed: 1, green: 160 / 255, blue: 80 / 255, alpha: 0.16)),
        (1, CGColor(srgbRed: 1, green: 140 / 255, blue: 60 / 255, alpha: 0.10)),
    ]
    static let vignetteStops: [(CGFloat, CGColor)] = [
        (0.55, CGColor(srgbRed: 40 / 255, green: 30 / 255, blue: 20 / 255, alpha: 0)),
        (1, CGColor(srgbRed: 40 / 255, green: 30 / 255, blue: 20 / 255, alpha: 0.38)),
    ]

    // Both are ellipses that reach the farthest corner, like CSS radial gradients. Y points up.
    @MainActor static func lamp() -> CAGradientLayer { layer(lampStops, center: CGPoint(x: 0, y: 1), radius: 2.0.squareRoot()) }
    @MainActor static func vignette() -> CAGradientLayer { layer(vignetteStops, center: CGPoint(x: 0.5, y: 0.5), radius: 0.5.squareRoot()) }

    @MainActor private static func layer(_ stops: [(CGFloat, CGColor)], center: CGPoint, radius: CGFloat) -> CAGradientLayer {
        let g = CAGradientLayer()
        g.type = .radial
        g.colors = stops.map(\.1)
        g.locations = stops.map { NSNumber(value: Double($0.0)) }
        g.startPoint = center
        g.endPoint = CGPoint(x: center.x + radius, y: center.y - radius)
        return g
    }
}

@MainActor
final class OverlayController {
    private struct RenderKey: Equatable { let texture: String; let grain: Double; let generation: Int; var draft = false }

    private let model: AppModel
    private var screens: [ScreenOverlay] = []
    private var generation = 0
    private var displayed: RenderKey?
    private var rendering = false
    private struct Scene: Equatable { let look: Appearance; let dark: Bool; let key: RenderKey }
    private var scene: Scene?        // what the live layers show
    private var settle: Timer?
    private var sharpen = false
    private var lastStart = CFAbsoluteTime(0)
    private let queue = DispatchQueue(label: "com.local.mattedesk.render", qos: .userInteractive)
    private(set) var renderCount = 0

    init(model: AppModel) {
        self.model = model
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                FixedSpace.shared?.hold(self.screens.filter(\.shown).map(\.panel))
            }
        }
        rebuild()
    }

    /// One panel per screen. Screens that didn't change keep their panel, so nothing flickers.
    private func rebuild() {
        var old = screens
        screens = NSScreen.screens.map { screen in
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let geometry = ScreenOverlay.Geometry(id: id, frame: screen.frame, scale: screen.backingScaleFactor)
            let space = screen.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
            if let i = old.firstIndex(where: { $0.geometry == geometry && $0.colorSpace == space }) { return old.remove(at: i) }
            generation += 1
            return ScreenOverlay(geometry, colorSpace: space)
        }
        old.forEach { $0.close() }
        for s in screens {
            log.notice("panel display=\(s.geometry.id) frame=\(NSStringFromRect(s.geometry.frame), privacy: .public) scale=\(s.geometry.scale) level=\(s.panel.level.rawValue) ignoresMouse=\(s.panel.ignoresMouseEvents)")
        }
        update()
    }

    /// Cheap. Safe to call on every slider tick.
    func update() {
        if model.isActive { renderIfNeeded() }
        // Wait for the first bitmap so the overlay fades in complete.
        let ready = displayed?.generation == generation
        if let displayed, ready {
            let next = Scene(look: model.look, dark: model.isDark, key: displayed)
            if next != scene {
                // The sharp image that follows a drag has already waited, so it settles at once.
                let sharpened = scene?.key.draft == true && !next.key.draft
                scene = next
                for s in screens { s.apply(next.look, dark: next.dark); s.setFlat(nil) }
                flattenSoon(after: sharpened ? 0 : 0.4)
            }
        }
        for s in screens { s.setShown(model.isActive && ready) }
    }

    /// Runs once, a moment after the last change. Nothing repeats while the overlay is at rest.
    private func flattenSoon(after delay: Double) {
        settle?.invalidate()
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.flatten() } }
        RunLoop.main.add(t, forMode: .common)
        settle = t
    }

    private func flatten() {
        guard let scene, !rendering else { return } // a finished render schedules this again
        if scene.key.draft {
            sharpen = true
            renderIfNeeded()
            return
        }
        let jobs = screens.map { ($0.images, $0.geometry.frame.size, $0.colorSpace) }
        queue.async {
            let flat = jobs.map { images, size, space in
                images.flatMap { Compositor.flatten(scene.look, dark: scene.dark, images: $0, size: size, colorSpace: space) }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.scene == scene, self.screens.count == flat.count else { return }
                    for (screen, image) in zip(self.screens, flat) { screen.setFlat(image) }
                }
            }
        }
    }

    var isSharp: Bool { displayed?.draft == false }
    var isFlat: Bool { screens.allSatisfy(\.isFlat) }
    func flatError() -> (pixel: Int, area: Double)? { screens.compactMap { $0.flatError(model.look, dark: model.isDark) }.max { $0.area < $1.area } }

    /// At most one render in flight and 30 starts per second. Values that arrive in between
    /// are skipped, and the newest one always wins.
    private func renderIfNeeded() {
        var key = RenderKey(texture: model.look.texture, grain: model.look.grain, generation: generation)
        if key == displayed { return }
        // While grain is being dragged, draw at half resolution. flatten() asks for the sharp one.
        let dragging = displayed.map { $0.generation == generation && $0.texture == key.texture && $0.grain != key.grain } ?? false
        key.draft = !sharpen && (dragging || displayed?.draft == true)
        guard key != displayed, !rendering, !screens.isEmpty else { return }
        rendering = true
        sharpen = false
        let wait = max(0, 1.0 / 30 - (CFAbsoluteTimeGetCurrent() - lastStart))
        lastStart = CFAbsoluteTimeGetCurrent() + wait
        let divisor = key.draft ? 2 : 1
        let jobs = screens.map { screen -> ((Int, Int), Double, CGColorSpace) in
            let (w, h) = screen.pixelSize
            return ((w / divisor, h / divisor), Double(screen.geometry.scale) * key.grain / 100 / Double(divisor), screen.colorSpace)
        }
        queue.asyncAfter(deadline: .now() + wait) {
            let tiles = TextureStore.shared.tiles(key.texture)
            let images = jobs.map { size, scale, space -> RenderedTexture? in
                guard let tone = TextureRenderer.render(tiles.tone, width: size.0, height: size.1, pixelsPerTexel: scale, colorSpace: space),
                      let relief = TextureRenderer.render(tiles.relief, width: size.0, height: size.1, pixelsPerTexel: scale, colorSpace: space)
                else { return nil }
                return RenderedTexture(tone: tone, relief: relief)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(key, images) } }
        }
    }

    private func finish(_ key: RenderKey, _ images: [RenderedTexture?]) {
        rendering = false
        renderCount += 1
        if key.generation == generation { // otherwise the screens changed while rendering
            let crossfade = displayed?.generation == key.generation && displayed?.texture != key.texture
            for (screen, image) in zip(screens, images) { if let image { screen.setImages(image, crossfade: crossfade) } }
            displayed = key
        }
        update()
    }

    var panels: [NSPanel] { screens.map(\.panel) }
}
