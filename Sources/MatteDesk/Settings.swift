import AppKit
import Combine
import ServiceManagement

struct RGB: Equatable, Hashable {
    var r, g, b: Double
    init(_ hex: UInt32) {
        r = Double(hex >> 16 & 255) / 255; g = Double(hex >> 8 & 255) / 255; b = Double(hex & 255) / 255
    }
    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .white
        r = c.redComponent; g = c.greenComponent; b = c.blueComponent
    }
    var hex: UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32((max(0, min(1, v)) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
    func cg(_ alpha: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: alpha) }
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
}

struct TintOption: Identifiable {
    let id, name: String
    let color: RGB

    static let all: [TintOption] = [
        .init(id: "ivory", name: "Ivory", color: RGB(0xfff6e0)), .init(id: "cream", name: "Cream", color: RGB(0xf6e7c8)),
        .init(id: "sepia", name: "Sepia", color: RGB(0xe9cfa1)), .init(id: "sand", name: "Sand", color: RGB(0xe6d3b3)),
        .init(id: "blush", name: "Blush", color: RGB(0xf4dcd6)), .init(id: "rose", name: "Rose", color: RGB(0xefd0d6)),
        .init(id: "lavender", name: "Lavender", color: RGB(0xe3dcf2)), .init(id: "mist", name: "Mist", color: RGB(0xd9e6f0)),
        .init(id: "sky", name: "Sky", color: RGB(0xcfe3f5)), .init(id: "sage", name: "Sage", color: RGB(0xdde8d3)),
        .init(id: "mint", name: "Mint", color: RGB(0xd4efe3)), .init(id: "stone", name: "Stone", color: RGB(0xdedad2)),
        .init(id: "ash", name: "Ash", color: RGB(0xd9d9d9)), .init(id: "amber", name: "Amber", color: RGB(0xffcf87)),
        .init(id: "ink", name: "Ink", color: RGB(0x2a3140)),
    ]
}

/// Everything that affects how the overlay looks.
struct Appearance: Equatable {
    static let noTint = "none", customTint = "custom"

    var texture = "cotton"
    var intensity = 35.0
    var darkIntensity = 45.0
    var relief = 40.0
    var grain = 100.0
    var tint = Appearance.noTint
    var tintStrength = 12.0
    var warmth = 0.0
    var vignette = 0.0
    var customColor: UInt32 = 0xf2dcc0

    var tintColor: RGB? {
        switch tint {
        case Appearance.noTint: return nil
        case Appearance.customTint: return RGB(customColor)
        default: return TintOption.all.first { $0.id == tint }?.color
        }
    }

    func toneOpacity(dark: Bool) -> Double { (1 - relief / 100 * 0.8) * (dark ? darkIntensity : intensity) / 100 }
    func reliefOpacity(dark: Bool) -> Double { min(1, relief / 100 * 1.1) * (dark ? darkIntensity : intensity) / 100 }
    var tintOpacity: Double { tintColor == nil ? 0 : tintStrength / 100 }
}

struct Look: Identifiable {
    let id, name, note: String
    let appearance: Appearance

    private init(_ name: String, _ note: String, _ texture: String, _ intensity: Double, _ dark: Double, relief: Double,
                 grain: Double = 100, tint: String = Appearance.noTint, _ strength: Double = 0,
                 warmth: Double = 0, vignette: Double = 0) {
        id = name; self.name = name; self.note = note
        appearance = Appearance(texture: texture, intensity: intensity, darkIntensity: dark, relief: relief, grain: grain,
                                tint: tint, tintStrength: strength, warmth: warmth, vignette: vignette)
    }

    func matches(_ a: Appearance) -> Bool {
        var mine = appearance
        mine.customColor = a.customColor
        if mine.tint == Appearance.noTint { mine.tintStrength = a.tintStrength }
        return mine == a
    }

    static let all: [Look] = [
        Look("Classic paper", "Soft cotton, ivory", "cotton", 35, 45, relief: 40, tint: "ivory", 10),
        Look("Sketchbook", "Toothy cold press", "coldpress", 45, 50, relief: 75),
        Look("Night reading", "Warm felt by lamplight", "felt", 30, 55, relief: 30, grain: 110, tint: "sepia", 18, warmth: 45, vignette: 25),
        Look("Old library", "Aged parchment", "parchment", 50, 50, relief: 35, grain: 120, tint: "sepia", 22, warmth: 15, vignette: 45),
        Look("Newsroom", "Dry newsprint", "newsprint", 45, 50, relief: 20, tint: "stone", 14),
        Look("Zen", "Long washi fibers", "washi", 40, 45, relief: 50, tint: "sage", 12, vignette: 10),
        Look("Linen desk", "Woven and sunlit", "linen", 40, 45, relief: 55, tint: "sand", 10, warmth: 10, vignette: 15),
        Look("Darkroom", "Film grain, soft edges", "film", 30, 60, relief: 0, vignette: 30),
    ]
}

struct Rules: Equatable {
    var excludedApps: [String] = []
    var scheduleOn = false
    var start = 18 * 60   // minutes after midnight
    var end = 8 * 60
    var snoozeUntil: Date?

    /// True when the schedule allows the texture. Handles ranges that cross midnight.
    func scheduleAllows(minute: Int) -> Bool {
        guard scheduleOn, start != end else { return true }
        return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    /// The next moment the answer could change by the clock alone.
    func nextChange(after now: Date, calendar: Calendar = .current) -> Date? {
        var dates = [Date]()
        if let s = snoozeUntil, s > now { dates.append(s) }
        if scheduleOn && start != end {
            for m in [start, end] { if let d = Rules.next(minute: m, after: now, calendar) { dates.append(d) } }
        }
        return dates.min()
    }

    static func next(minute m: Int, after now: Date, _ calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: m / 60, minute: m % 60, second: 0),
                          matchingPolicy: .nextTime)
    }

    static func minute(of date: Date, _ calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

enum Activity: Equatable {
    case on, off, paused(Date), excluded(String), outsideSchedule(Date)

    static func resolve(enabled: Bool, rules: Rules, frontmost: String?, now: Date, calendar: Calendar = .current) -> Activity {
        if !enabled { return .off }
        if let until = rules.snoozeUntil, until > now { return .paused(until) }
        if let app = frontmost, rules.excludedApps.contains(app) { return .excluded(app) }
        if !rules.scheduleAllows(minute: Rules.minute(of: now, calendar)) {
            return .outsideSchedule(Rules.next(minute: rules.start, after: now, calendar) ?? now)
        }
        return .on
    }
}

@MainActor
final class AppModel: ObservableObject {
    enum Tab: String, CaseIterable { case looks = "Looks", texture = "Texture", color = "Color", rules = "Rules" }

    @Published var enabled: Bool { didSet { if enabled != oldValue { defaults.set(enabled, forKey: "enabled"); evaluate() } } }
    @Published var look: Appearance { didSet { if look != oldValue { save(look, oldValue); onChange?() } } }
    @Published var rules: Rules { didSet { if rules != oldValue { save(rules); evaluate() } } }
    @Published private(set) var activity: Activity = .on
    @Published private(set) var isDark = false
    @Published private(set) var frontmost: String?
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginMessage: String?
    @Published var tab: Tab = .looks

    /// Called after any change that the overlay needs to reflect.
    var onChange: (() -> Void)?
    private let defaults: UserDefaults
    private var timer: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func number(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            guard let v = defaults.object(forKey: key) as? NSNumber, v.doubleValue.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, v.doubleValue))
        }
        let d = Appearance()
        var a = d
        a.texture = TextureEngine.info(defaults.string(forKey: "texture") ?? d.texture).id
        a.intensity = number("intensity", d.intensity, 0...100)
        a.darkIntensity = number("darkIntensity", d.darkIntensity, 0...100)
        a.relief = number("relief", d.relief, 0...100)
        a.grain = number("grain", d.grain, 50...300)
        a.tint = defaults.string(forKey: "tint") ?? d.tint
        a.tintStrength = number("tintStrength", d.tintStrength, 0...50)
        a.warmth = number("warmth", d.warmth, 0...100)
        a.vignette = number("vignette", d.vignette, 0...100)
        a.customColor = UInt32(number("customColor", Double(d.customColor), 0...Double(0xffffff)))
        look = a

        var r = Rules()
        r.excludedApps = defaults.stringArray(forKey: "excludedApps") ?? []
        r.scheduleOn = defaults.bool(forKey: "scheduleOn")
        r.start = Int(number("scheduleStart", Double(r.start), 0...1439))
        r.end = Int(number("scheduleEnd", Double(r.end), 0...1439))
        r.snoozeUntil = defaults.object(forKey: "snoozeUntil") as? Date
        rules = r
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        isDark = Self.systemIsDark
        evaluate()
    }

    private func save(_ a: Appearance, _ old: Appearance) {
        func put<T: Equatable>(_ key: String, _ path: KeyPath<Appearance, T>) {
            if a[keyPath: path] != old[keyPath: path] { defaults.set(a[keyPath: path], forKey: key) }
        }
        put("texture", \.texture); put("intensity", \.intensity); put("darkIntensity", \.darkIntensity)
        put("relief", \.relief); put("grain", \.grain); put("tint", \.tint); put("tintStrength", \.tintStrength)
        put("warmth", \.warmth); put("vignette", \.vignette)
        if a.customColor != old.customColor { defaults.set(Int(a.customColor), forKey: "customColor") }
    }

    private func save(_ r: Rules) {
        defaults.set(r.excludedApps, forKey: "excludedApps")
        defaults.set(r.scheduleOn, forKey: "scheduleOn")
        defaults.set(r.start, forKey: "scheduleStart")
        defaults.set(r.end, forKey: "scheduleEnd")
        defaults.set(r.snoozeUntil, forKey: "snoozeUntil")
    }

    // MARK: System events

    func startObserving() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.appActivated(id) }
        }
        appActivated(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)

        // The clock can jump while the Mac sleeps or when the user changes it.
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.themeChanged() }
        }
        refreshLoginState()
    }

    private static var systemIsDark: Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }

    private func themeChanged() {
        isDark = Self.systemIsDark
        onChange?()
    }

    func previewDark(_ dark: Bool) { isDark = dark }

    private func appActivated(_ id: String?) {
        // Opening our own popover must not change which app counts as "in use".
        guard let id, id != Bundle.main.bundleIdentifier else { return }
        frontmost = id
        evaluate()
    }

    func previewFrontmost(_ id: String) { frontmost = id; evaluate() }

    private func evaluate() {
        let now = Date()
        if let s = rules.snoozeUntil, s <= now { rules.snoozeUntil = nil; return } // didSet re-enters
        activity = Activity.resolve(enabled: enabled, rules: rules, frontmost: frontmost, now: now)
        timer?.invalidate()
        timer = nil
        if let next = rules.nextChange(after: now) {
            let t = Timer(fire: next.addingTimeInterval(0.05), interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            }
            t.tolerance = 1
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        onChange?()
    }

    // MARK: Actions

    var isActive: Bool { activity == .on }

    /// What the main switch shows: on unless turned off or paused by the user.
    var switchOn: Bool {
        get { if case .paused = activity { return false }; return enabled }
        set {
            if rules.snoozeUntil != nil { rules.snoozeUntil = nil }
            enabled = newValue
        }
    }

    func toggle() { switchOn.toggle() }

    func apply(_ preset: Look) {
        var next = preset.appearance
        next.customColor = look.customColor
        if next.tint == Appearance.noTint { next.tintStrength = look.tintStrength }
        look = next
        if !switchOn { switchOn = true }
    }

    func pick(tint: String) {
        var next = look
        next.tint = tint
        if tint != Appearance.noTint && next.tintStrength < 1 { next.tintStrength = Appearance().tintStrength }
        look = next
    }

    func snooze(minutes: Int) { rules.snoozeUntil = Date().addingTimeInterval(Double(minutes) * 60) }

    func snoozeUntilTomorrow() { rules.snoozeUntil = Rules.next(minute: 8 * 60, after: Self.startOfTomorrow(Date())) }

    static func startOfTomorrow(_ now: Date, _ calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now)!)
    }

    func exclude(_ id: String) { if !rules.excludedApps.contains(id) { rules.excludedApps.append(id) } }
    func include(_ id: String) { rules.excludedApps.removeAll { $0 == id } }

    func setLaunchAtLogin(_ on: Bool) {
        loginMessage = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginMessage = "macOS said: \(error.localizedDescription)"
        }
        refreshLoginState()
    }

    func refreshLoginState() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        if status == .requiresApproval { loginMessage = "Allow Matte Desk in System Settings, under Login Items." }
    }

    // MARK: Text

    var statusText: String {
        switch activity {
        case .on: return TextureEngine.info(look.texture).name
        case .off: return "Off"
        case .paused(let until): return "Paused until \(Self.describe(until))"
        case .excluded(let app): return "Off while using \(Self.appName(app))"
        case .outsideSchedule(let start): return "Off until \(Self.describe(start))"
        }
    }

    static func describe(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? time : "tomorrow, \(time)"
    }

    private static var names: [String: String] = [:]
    static func appName(_ id: String) -> String {
        if let hit = names[id] { return hit }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name = url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
        names[id] = name
        return name
    }

    static func appIcon(_ id: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: .application)
    }
}
