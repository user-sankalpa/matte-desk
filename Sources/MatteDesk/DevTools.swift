import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Command-line checks: --render-sheet, --dump-tiles, --self-test, --live-test, --snapshot-ui.
@MainActor
enum DevTools {
    static func run(_ flag: String, _ args: [String]) -> Int32 {
        switch (flag, args.first) {
        case ("--render-sheet", let path?): return renderSheet(path, boost: args.count > 1 ? Double(args[1]) ?? 1 : 1)
        case ("--dump-tiles", let path?): return dumpTiles(path)
        case ("--snapshot-ui", let path?): return snapshotUI(path)
        case ("--live-test", _): return liveTest(snapshot: args.first)
        case ("--self-test", _): return selfTest()
        default:
            print("usage: MatteDesk [--render-sheet out.png [boost] | --dump-tiles dir | --snapshot-ui dir | --self-test | --live-test [popover.png]]")
            return 2
        }
    }

    // MARK: Contact sheet

    /// All 20 textures at default settings, each over a white half and a black half.
    private static func renderSheet(_ path: String, boost: Double) -> Int32 {
        let cols = 4, cell = CGSize(width: 340, height: 220), gap = 24.0, caption = 26.0, scale = 2.0
        let rows = (TextureEngine.all.count + cols - 1) / cols
        let size = CGSize(width: gap + Double(cols) * (cell.width + gap), height: gap + Double(rows) * (cell.height + caption + gap))
        let ctx = Compositor.bitmap(width: Int(size.width * scale), height: Int(size.height * scale), scale: scale)
        ctx.setFillColor(RGB(0x8a8580).cg())
        ctx.fill(CGRect(origin: .zero, size: size))
        for (i, info) in TextureEngine.all.enumerated() {
            let x = gap + Double(i % cols) * (cell.width + gap)
            let y = size.height - gap - cell.height - Double(i / cols) * (cell.height + caption + gap)
            var a = Appearance()
            a.texture = info.id
            let half = CGSize(width: cell.width / 2, height: cell.height)
            for (dark, dx) in [(false, 0.0), (true, half.width)] {
                let rect = CGRect(origin: CGPoint(x: x + dx, y: y), size: half)
                ctx.setFillColor(dark ? .black : .white)
                ctx.fill(rect)
                Compositor.draw(a, dark: dark, in: rect, scale: scale, ctx: ctx, boost: boost)
            }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSAttributedString(string: "\(info.name)  (\(info.group.rawValue))", attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white,
            ]).draw(at: CGPoint(x: x, y: y - 21))
        }
        guard let image = ctx.makeImage(), TextureRenderer.writePNG(image, to: URL(fileURLWithPath: path)) else {
            print("could not write \(path)"); return 1
        }
        print("wrote \(path) (\(image.width)x\(image.height))")
        return 0
    }

    /// Raw signed tiles as little-endian Int16, for comparison with the JavaScript reference.
    private static func dumpTiles(_ dir: String) -> Int32 {
        for info in TextureEngine.all {
            let t = TextureEngine.generate(info)
            for (kind, tile) in [("tone", t.tone), ("relief", t.relief)] {
                let data = tile.values.withUnsafeBufferPointer { Data(buffer: $0) }
                do { try data.write(to: URL(fileURLWithPath: "\(dir)/\(info.id)-\(kind).i16")) } catch { print(error); return 1 }
            }
        }
        return 0
    }

    // MARK: Self test

    private static func selfTest() -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("\(ok ? "PASS" : "FAIL")  \(what)")
            if !ok { failures += 1 }
        }
        func ms(_ body: () -> Void) -> Double {
            let t = DispatchTime.now().uptimeNanoseconds
            body()
            return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
        }

        print("== Generation time (tone + relief, no cache)")
        var pairs: [(TextureInfo, TilePair)] = [], slowest = 0.0
        for info in TextureEngine.all {
            var pair: TilePair!
            let t = ms { pair = TextureEngine.generate(info) }
            pairs.append((info, pair))
            slowest = max(slowest, t)
            print(String(format: "      %@ %6.1f ms", info.name.padding(toLength: 11, withPad: " ", startingAt: 0), t))
        }
        check(slowest < 100, String(format: "every texture under 100 ms (slowest %.1f ms)", slowest))

        print("== PNG cache round trip")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mattedesk-\(UUID().uuidString).png")
        var lossless = true
        for (_, pair) in pairs {
            for tile in [pair.tone, pair.relief] {
                let ok = TextureRenderer.image(of: tile).map { TextureRenderer.writePNG($0, to: tmp) } ?? false
                if !ok || TextureRenderer.readTile(tmp) != tile { lossless = false }
            }
        }
        try? FileManager.default.removeItem(at: tmp)
        check(lossless, "all 40 tiles survive the cache unchanged")

        print("== Full-screen render, 3024x1964, both layers")
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        for grain in [50.0, 100, 137, 300] {
            func cpu() -> Double {
                var r = rusage(); getrusage(RUSAGE_SELF, &r)
                return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) * 1000 + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1000
            }
            func cost(_ divisor: Int) -> (Double, Double) {
                let c = cpu()
                let t = (0..<8).map { _ in ms {
                    for tile in [pairs[0].1.tone, pairs[0].1.relief] {
                        _ = TextureRenderer.render(tile, width: 3024 / divisor, height: 1964 / divisor, pixelsPerTexel: 2 * grain / 100 / Double(divisor), colorSpace: space)
                    }
                } }.min()!
                return (t, (cpu() - c) / 8)
            }
            let full = cost(1), draft = cost(2)
            print(String(format: "      grain %3.0f%%  full %5.1f ms (%5.1f ms of CPU), draft while dragging %4.1f ms (%4.1f ms of CPU)", grain, full.0, full.1, draft.0, draft.1))
        }

        print("== Seams: difference between adjacent columns/rows at tile joins vs. everywhere")
        var cases: [(name: String, tile: Tile, grain: Double)] = []
        for grain in [50.0, 73, 100, 137, 210, 300] {
            for (info, pair) in pairs {
                cases.append(("\(info.id) tone at \(Int(grain))%", pair.tone, grain))
                cases.append(("\(info.id) relief at \(Int(grain))%", pair.relief, grain))
            }
        }
        let work = cases
        // Phase 0 measures the real joins. Phases 1...7 are controls at eighths of a tile, where a
        // seam is impossible, so they show how far chance alone can go.
        let phases = 8
        var scores = [Double](repeating: 0, count: work.count * phases)
        scores.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: work.count) { i in
                let ppt = 2 * work[i].grain / 100
                let img = TextureRenderer.render(work[i].tile, width: 3024, height: 1964, pixelsPerTexel: ppt, colorSpace: space)!
                let found = seamScores(img, period: 512 * ppt, phases: phases)
                for k in 0..<phases { out[i * phases + k] = found[k] }
            }
        }
        let joins = work.indices.map { scores[$0 * phases] }
        let control = scores.indices.filter { $0 % phases != 0 }.map { scores[$0] }
        let worst = joins.max()!, at = work[joins.firstIndex(of: worst)!].name
        func summary(_ v: [Double]) -> String {
            let over = v.filter { $0 > 1 }.count
            return String(format: "worst %.3fx, mean %.3fx, above 1x in %d of %d (%.1f%%)", v.max()!, v.reduce(0, +) / Double(v.count), over, v.count, 100 * Double(over) / Double(v.count))
        }
        print("      real joins:         \(summary(joins)), worst is \(at)")
        print("      controls, mid-tile: \(summary(control))")
        check(worst <= control.max()!, "joins are no stronger than places where a seam is impossible")
        check(work.filter { $0.grain == 100 }.allSatisfy { shiftIsInvisible($0.tile) }, "moving the tile edge 128 texels gives the same picture, pixel for pixel")
        let cottonScore = seamDetail(pairs[0].1.tone, grain: 137)
        print("      cotton tone at 137%: \(cottonScore)")
        let broken = brokenTileScore(pairs[0].1.tone)
        print(String(format: "      deliberately broken tile scores %.2fx", broken))
        check(broken > control.max()! * 1.2, "the seam check does catch a tile with a deliberate faint seam")

        print("== Premultiplied alpha")
        let img = TextureRenderer.render(pairs[0].1.relief, width: 1200, height: 900, pixelsPerTexel: 2.74, colorSpace: space)!
        let data = img.dataProvider!.data! as Data
        var valid = true
        for k in stride(from: 0, to: data.count, by: 4) {
            let blue = data[k], green = data[k + 1], red = data[k + 2], alpha = data[k + 3]
            if blue > alpha || blue != green || blue != red { valid = false; break }
        }
        check(valid, "color never exceeds alpha")

        rulesTests(check)
        placementTests(check)
        settingsTests(check)
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }

    /// For each pair of adjacent columns (or rows): the mean absolute difference, and the size of
    /// the mean signed difference. A visible line is a consistent jump, which the second one isolates.
    nonisolated private static func steps(_ image: CGImage, columns: Bool) -> (absolute: [Double], signed: [Double]) {
        let w = image.width, h = image.height, data = image.dataProvider!.data!
        let p = CFDataGetBytePtr(data)!.withMemoryRebound(to: UInt32.self, capacity: w * h) { $0 }
        @inline(__always) func value(_ k: Int) -> Int { let v = p[k]; return 2 * Int(v & 255) - Int(v >> 24) } // white - black
        let n = (columns ? w : h) - 1
        var sums = [Int](repeating: 0, count: n), signed = sums
        for y in 0..<(columns ? h : h - 1) {
            for x in 0..<(columns ? w - 1 : w) {
                let d = value(y * w + x + (columns ? 1 : w)) - value(y * w + x), i = columns ? x : y
                sums[i] += abs(d); signed[i] += d
            }
        }
        let size = Double(columns ? h : w)
        return (sums.map { Double($0) / size }, signed.map { abs(Double($0)) / size })
    }

    /// For each phase: the largest step at that position in any tile, divided by the largest step
    /// anywhere else. Covers rows and columns and both kinds of step.
    nonisolated private static func seamScores(_ image: CGImage, period: Double, phases: Int) -> [Double] {
        var score = [Double](repeating: 0, count: phases)
        for columns in [true, false] {
            let both = steps(image, columns: columns)
            for s in [both.absolute, both.signed] {
                for phase in 0..<phases {
                    var joins = Set<Int>()
                    for k in 0...Int(Double(s.count) / period) {
                        let c = Int(((Double(k) + Double(phase) / Double(phases)) * period).rounded())
                        if c == 0 { continue } // the screen edge, not a join
                        for d in -2...1 where c + d >= 0 && c + d < s.count { joins.insert(c + d) }
                    }
                    guard !joins.isEmpty else { continue }
                    let elsewhere = s.indices.filter { !joins.contains($0) }.map { s[$0] }.max()!
                    score[phase] = max(score[phase], joins.map { s[$0] }.max()! / elsewhere)
                }
            }
        }
        return score
    }

    /// Rolls the tile by 128 texels (352 px at 137.5%) and compares with the original, moved to match.
    private static func shiftIsInvisible(_ tile: Tile) -> Bool {
        let n = Canvas.n, shift = 128, ppt = 2.75, px = 352, w = 2400, h = 1000
        var rolled = tile
        for y in 0..<n { for x in 0..<n { rolled.values[y * n + x] = tile.values[y * n + (x + shift) % n] } }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let a = TextureRenderer.render(tile, width: w, height: h, pixelsPerTexel: ppt, colorSpace: space)!.dataProvider!.data! as Data
        let b = TextureRenderer.render(rolled, width: w, height: h, pixelsPerTexel: ppt, colorSpace: space)!.dataProvider!.data! as Data
        for y in 0..<h {
            let row = y * w * 4
            if a[(row + px * 4)..<(row + w * 4)] != b[row..<(row + (w - px) * 4)] { return false }
        }
        return true
    }

    private static func seamDetail(_ tile: Tile, grain: Double) -> String {
        let ppt = 2 * grain / 100, period = 512 * ppt
        let img = TextureRenderer.render(tile, width: 3024, height: 1964, pixelsPerTexel: ppt, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        let s = steps(img, columns: true).absolute
        let mean = s.reduce(0, +) / Double(s.count)
        let joins = [1.0, 2.0].map { k -> String in
            let c = Int((k * period).rounded())
            return String(format: "x=%d step %.2f", c, s[(c - 2)...(c + 1)].max()!)
        }
        return joins.joined(separator: ", ") + String(format: "; all columns mean %.2f, max %.2f", mean, s.max()!)
    }

    /// Adds a faint brightness ramp (31 of 255 levels, before the overlay's opacity) so the left and right edges no longer match.
    private static func brokenTileScore(_ tile: Tile) -> Double {
        var broken = tile
        for k in broken.values.indices { broken.values[k] += Int16(k % 512) / 16 }
        let img = TextureRenderer.render(broken, width: 3024, height: 1964, pixelsPerTexel: 2.74, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        return seamScores(img, period: 512 * 2.74, phases: 1)[0]
    }

    private static func rulesTests(_ check: (Bool, String) -> Void) {
        print("== Rules")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
        func resolve(_ r: Rules, _ now: Date, app: String? = nil, on: Bool = true) -> Activity {
            Activity.resolve(enabled: on, rules: r, frontmost: app, now: now, calendar: cal)
        }
        var r = Rules(scheduleOn: true)
        check(resolve(r, at(20, 23)) == .on && resolve(r, at(20, 3)) == .on && resolve(r, at(20, 18)) == .on, "overnight schedule is on at 18:00, 23:00 and 03:00")
        check(resolve(r, at(20, 8)) == .outsideSchedule(at(20, 18)) && resolve(r, at(20, 17, 59)) == .outsideSchedule(at(20, 18)), "and off from 08:00 to 17:59")
        check(r.nextChange(after: at(20, 23), calendar: cal) == at(21, 8) && r.nextChange(after: at(20, 12), calendar: cal) == at(20, 18), "timer targets the next boundary")
        r.start = 9 * 60; r.end = 17 * 60
        check(resolve(r, at(20, 12)) == .on && resolve(r, at(20, 20)) == .outsideSchedule(at(21, 9)), "daytime schedule works")
        var s = Rules(snoozeUntil: at(20, 15, 40))
        check(resolve(s, at(20, 15)) == .paused(at(20, 15, 40)) && resolve(s, at(20, 15, 41)) == .on, "pause ends on time")
        s = Rules(excludedApps: ["com.example.video"])
        check(resolve(s, at(20, 12), app: "com.example.video") == .excluded("com.example.video") && resolve(s, at(20, 12), app: "com.example.other") == .on, "excluded app turns it off")
        check(resolve(s, at(20, 12), on: false) == .off, "the main switch wins")
    }

    private static func placementTests(_ check: (Bool, String) -> Void) {
        print("== Where the controls open")
        let size = PopoverView.size
        func test(_ name: String, icon: NSRect?, visible: NSRect) {
            let f = ControlPanel.place(size: size, icon: icon, visible: visible)
            check(visible.contains(f) && f.width == size.width && (icon.map { f.maxY <= $0.minY } ?? true), "\(name): \(NSStringFromRect(f))")
        }
        test("MacBook with a notch", icon: NSRect(x: 1264, y: 1130, width: 38, height: 39), visible: NSRect(x: 0, y: 0, width: 1800, height: 1130))
        test("icon at the right edge", icon: NSRect(x: 1770, y: 1130, width: 30, height: 39), visible: NSRect(x: 0, y: 0, width: 1800, height: 1130))
        test("second display, left and lower", icon: NSRect(x: -700, y: 600, width: 30, height: 24), visible: NSRect(x: -1920, y: -456, width: 1920, height: 1056))
        test("full-screen app", icon: NSRect(x: 1264, y: 1130, width: 38, height: 39), visible: NSRect(x: 0, y: 0, width: 1800, height: 1169))
        test("icon hidden by macOS", icon: nil, visible: NSRect(x: 0, y: 0, width: 1800, height: 1130))
        test("very short screen", icon: NSRect(x: 500, y: 476, width: 30, height: 24), visible: NSRect(x: 0, y: 0, width: 800, height: 476))
    }

    private static func settingsTests(_ check: (Bool, String) -> Void) {
        print("== Settings")
        let suite = "com.local.mattedesk.dev-test"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let m = AppModel(defaults: defaults)
        check(m.look == Appearance() && m.enabled && m.activity == .on, "first launch uses the defaults")
        m.apply(Look.all[2])
        m.look.customColor = 0x123456
        m.rules.scheduleOn = true; m.rules.start = 600; m.rules.excludedApps = ["a.b"]
        m.snooze(minutes: 30)
        let again = AppModel(defaults: defaults)
        check(again.look == m.look && again.rules.excludedApps == ["a.b"] && again.rules.start == 600 && again.rules.snoozeUntil == m.rules.snoozeUntil, "settings survive a relaunch")
        check(again.statusText.hasPrefix("Paused until"), "status: \(again.statusText)")
        again.toggle()
        check(again.rules.snoozeUntil == nil && again.switchOn, "toggling while paused resumes")
        again.rules.scheduleOn = false
        again.toggle()
        check(again.activity == .off && !again.switchOn, "toggling again turns it off")
        again.apply(Look.all[7])
        again.pick(tint: "sage")
        check(again.look.tintOpacity > 0 && again.switchOn, "picking a color after an untinted look is visible")
        check(Look.all.allSatisfy { l in again.apply(l); return l.matches(again.look) }, "every look shows as selected after it is applied")
        defaults.set(Double.nan, forKey: "grain"); defaults.set(9999, forKey: "intensity"); defaults.set("gone", forKey: "texture")
        let bad = AppModel(defaults: defaults)
        check(bad.look.grain == 100 && bad.look.intensity == 100 && bad.look.texture == "cotton", "damaged settings fall back safely")
    }

    // MARK: UI snapshots

    /// Renders every tab in light and dark, then drives a slider with real mouse events.
    private static func snapshotUI(_ dir: String) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let suite = "com.local.mattedesk.dev-ui"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults), thumbs = Thumbnails()
        model.apply(Look.all[0])
        model.rules.scheduleOn = true
        model.rules.start = 0; model.rules.end = 0
        model.rules.excludedApps = ["com.apple.Photos", "com.apple.TV"]
        model.previewFrontmost("com.apple.Safari")
        func spin(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }

        var loaded = false
        Task { @MainActor in await thumbs.load(); loaded = true }
        while !loaded { spin(0.05) }

        let host = NSHostingView(rootView: PopoverView(model: model, thumbnails: thumbs))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: PopoverView.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        for dark in [false, true] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            model.previewDark(dark)
            for tab in AppModel.Tab.allCases {
                model.tab = tab
                spin(0.6)
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 1 }
                host.cacheDisplay(in: host.bounds, to: rep)
                let url = URL(fileURLWithPath: "\(dir)/\(tab.rawValue.lowercased())-\(dark ? "dark" : "light").png")
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
        }

        // Drag the Looks slider from its current position to the middle.
        model.previewDark(false)
        model.tab = .looks
        spin(0.5)
        let before = model.look.intensity
        func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
            let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: PopoverView.size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            window.sendEvent(e); spin(0.02)
        }
        // Found by scanning down the card, so the test doesn't depend on exact layout.
        var hit: Double?
        for y in stride(from: 130.0, to: 200, by: 6) where hit == nil {
            mouse(.leftMouseDown, 190, y); mouse(.leftMouseDragged, 260, y)
            if model.look.intensity != before { hit = y }
            mouse(.leftMouseUp, 260, y)
        }
        print("slider drag: \(before) -> \(model.look.intensity) (track found at y=\(hit.map { "\($0)" } ?? "none"))")
        return hit == nil ? 1 : 0
    }

    // MARK: Live test

    /// Runs the real app for a few seconds with throwaway settings and checks how it behaves on screen.
    private static func liveTest(snapshot: String?) -> Int32 {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print("\(ok ? "PASS" : "FAIL")  \(what)"); if !ok { failures += 1 } }
        func spin(_ t: Double) { // pumps events, as app.run() would
            let end = Date().addingTimeInterval(t)
            while let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
        }
        let suite = "com.local.mattedesk.dev-live"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let app = NSApplication.shared
        let delegate = AppDelegate(defaults: defaults)
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        spin(1.5)
        let model = delegate.model, overlay = delegate.overlay!
        func visible() -> Bool { !overlay.panels.isEmpty && overlay.panels.allSatisfy(\.isVisible) }

        check(overlay.panels.count == NSScreen.screens.count && visible(), "\(overlay.panels.count) panel(s) for \(NSScreen.screens.count) screen(s), all visible")
        check(zip(overlay.panels, NSScreen.screens).allSatisfy { $0.frame == $1.frame }, "each panel covers its whole screen")
        check(overlay.panels.allSatisfy { $0.ignoresMouseEvents && !$0.canBecomeKey && !$0.isOpaque && !$0.hasShadow }, "panels pass clicks through and cannot take focus")

        // Drag grain for two seconds at 120 events per second while timing the main thread.
        let before = overlay.renderCount
        var slowest = 0.0, ticks = 0
        let start = Date()
        while Date().timeIntervalSince(start) < 2 {
            let t = CFAbsoluteTimeGetCurrent()
            model.look.grain = 175 + 125 * sin(Double(ticks) / 20)
            slowest = max(slowest, CFAbsoluteTimeGetCurrent() - t)
            ticks += 1
            spin(1.0 / 120)
        }
        spin(0.3)
        let renders = overlay.renderCount - before
        check(renders > 20 && Double(renders) <= 2.3 * 30 + 2, "grain drag: \(ticks) changes became \(renders) renders in 2 s (30 per second at most)")
        check(slowest < 0.008, String(format: "slowest slider change blocked the interface for %.2f ms", slowest * 1000))

        spin(0.5)
        check(overlay.isFlat && overlay.isSharp, "once settled, the overlay is a single flat layer at full resolution")
        model.look.intensity -= 1
        check(!overlay.isFlat, "any change shows the live layers at once")
        var worst = (pixel: 0, area: 0.0), compared = 0
        for look in Look.all {
            model.apply(look); spin(0.35)
            guard let e = overlay.flatError() else { continue }
            compared += 1
            worst = (max(worst.pixel, e.pixel), max(worst.area, e.area))
        }
        check(compared == Look.all.count && worst.area < 1.5, String(format: "flattening is invisible in every look: areas shift by at most %.2f of 255 levels, single pixels by %d", worst.area, worst.pixel))

        let settled = overlay.renderCount
        for i in 0..<100 {
            let v = Double(i)
            model.look.intensity = v; model.look.darkIntensity = v; model.look.relief = v
            model.look.warmth = v; model.look.vignette = v; model.look.tintStrength = v / 2
        }
        for tint in TintOption.all { model.pick(tint: tint.id) }
        spin(0.3)
        check(overlay.renderCount == settled, "intensity, relief, color, warmth and edge changes never re-render")

        for info in TextureEngine.all { model.look.texture = info.id; spin(0.03) }
        spin(0.3)
        check(overlay.renderCount > settled && visible(), "switching through all 20 textures quickly works")

        func pressHotKey() {
            var event: EventRef?
            CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
            SendEventToEventTarget(event, GetApplicationEventTarget())
            ReleaseEvent(event)
        }
        pressHotKey(); spin(0.6)
        check(!model.enabled && overlay.panels.allSatisfy { !$0.isVisible }, "hot key handler turns it off, and the panel leaves the screen")
        pressHotKey(); spin(0.6)
        check(model.enabled && visible(), "and on again")

        let real = model.frontmost
        model.exclude("com.example.video"); model.previewFrontmost("com.example.video"); spin(0.5)
        check(!visible(), "off while an excluded app is in front")
        model.previewFrontmost(real ?? "com.apple.finder"); spin(0.5)
        check(visible(), "back when another app is in front")
        model.rules.snoozeUntil = Date().addingTimeInterval(1); spin(0.6)
        let paused = !visible()
        spin(1.8)
        check(paused && visible() && model.rules.snoozeUntil == nil, "a pause ends by itself")

        // A real click elsewhere closes the panel, as it should. If someone is using the Mac,
        // the results mean nothing, so try again.
        for attempt in 1...4 {
            let clicks = delegate.outsideClicks
            var results: [(Bool, String)] = []
            let t = CFAbsoluteTimeGetCurrent()
            delegate.togglePanel()
            let opening = (CFAbsoluteTimeGetCurrent() - t) * 1000
            spin(0.6)
            let panel = delegate.panel!, icon = delegate.statusItem.button?.window?.frame ?? .zero
            let home = NSScreen.screens.first { $0.frame.contains(NSPoint(x: icon.midX, y: icon.midY)) } ?? NSScreen.main!
            print("      icon \(NSStringFromRect(icon)), panel \(NSStringFromRect(panel.frame)), visible \(NSStringFromRect(home.visibleFrame))")
            results.append((panel.isOpen && panel.isVisible, "the controls open and stay open"))
            results.append((home.visibleFrame.contains(panel.frame) && panel.frame.maxY <= icon.minY, "they are fully on the screen, below the icon"))
            results.append((overlay.panels.allSatisfy { panel.level > $0.level }, "they are above the texture"))
            results.append((opening < 100, String(format: "opening takes %.0f ms", opening)))
            if let snapshot, let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snapshot))
            }
            for tab in [AppModel.Tab.looks, .texture, .color] {
                model.tab = tab; spin(0.5)
                var times: [Double] = []
                for i in 0..<90 {
                    let t = CFAbsoluteTimeGetCurrent()
                    if tab == .color { model.look.warmth = Double(i) } else { model.look.darkIntensity = Double(i); model.look.intensity = Double(i) }
                    panel.contentView?.layoutSubtreeIfNeeded()
                    panel.displayIfNeeded()
                    CATransaction.flush()
                    times.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
                    spin(0.002)
                }
                times.sort()
                results.append((times[85] < 8, String(format: "%@ tab: one slider step takes %.1f ms, 95%% within %.1f ms (a 120 Hz frame is 8.3 ms)", tab.rawValue, times[45], times[85])))
            }
            results.append((model.frontmost == real, "opening them does not count as switching apps"))
            delegate.togglePanel()
            delegate.togglePanel() // the second half of one click, as macOS can deliver it
            spin(0.5)
            results.append((!panel.isOpen && !panel.isVisible, "a click on the icon closes them without opening them again" + (panel.isVisible ? " (open=\(panel.isOpen) visible=\(panel.isVisible) alpha=\(panel.alphaValue))" : "")))
            delegate.togglePanel(); spin(0.3)
            results.append((panel.isOpen, "a later click opens them"))
            model.previewFrontmost("com.example.other"); spin(0.4)
            results.append((!panel.isOpen && !panel.isVisible, "switching apps closes them"))
            _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false); spin(0.3)
            results.append((panel.isOpen, "opening the app again shows them"))
            panel.close(); model.previewFrontmost(real ?? "com.apple.finder"); spin(0.5)
            if delegate.outsideClicks != clicks && attempt < 4 { print("      interrupted by a real click, repeating"); continue }
            results.forEach { check($0.0, $0.1) }
            break
        }
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
