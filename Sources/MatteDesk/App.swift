import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    private let thumbnails = Thumbnails()
    private(set) var overlay: OverlayController!
    private var hotKey: HotKey!
    private(set) var statusItem: NSStatusItem!
    private(set) var panel: ControlPanel!
    private var closedAt = -1.0
    private(set) var outsideClicks = 0
    private var subscriptions: [AnyCancellable] = []
    private var monitors: [Any] = []

    init(defaults: UserDefaults = .standard) {
        model = AppModel(defaults: defaults)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlay = OverlayController(model: model)
        model.onChange = { [weak overlay] in overlay?.update() }
        model.startObserving()
        hotKey = HotKey { [weak model] in model?.toggle() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.icon()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        model.$activity.sink { [weak self] activity in
            self?.statusItem.button?.appearsDisabled = activity != .on
            self?.statusItem.button?.toolTip = activity == .on ? "Matte Desk" : "Matte Desk (not showing)"
        }.store(in: &subscriptions)

        panel = ControlPanel(content: PopoverView(model: model, thumbnails: thumbnails))
        startClosingOnOutsideEvents()
        Task { await thumbnails.load() }
    }

    @objc func togglePanel() {
        if panel.isOpen { closePanel(); return }
        // Clicking the icon while the panel is open may already have closed it on mouse-down.
        // Without this check the same click would open it again.
        if ProcessInfo.processInfo.systemUptime - closedAt < 0.3 { return }
        openPanel()
    }

    private func openPanel() {
        model.refreshLoginState()
        panel.open(below: statusItem.button)
    }

    /// Opening the app again from Finder or Spotlight shows the controls, so they can be reached
    /// even when macOS has no room for the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isOpen { openPanel() }
        return false
    }

    /// Closes the panel when the user clicks in another app, presses Escape, or switches apps.
    /// Mouse monitors need no permission.
    private func startClosingOnOutsideEvents() {
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.outsideClicks += 1; self?.closePanel() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, event.keyCode == 53, event.window === self.panel, self.panel.isOpen else { return false }
                self.closePanel()
                return true
            }
            return handled ? nil : event
        }) { monitors.append(m) }
        model.$frontmost.removeDuplicates().dropFirst().sink { [weak self] _ in self?.closePanel() }.store(in: &subscriptions)
    }

    private func closePanel() {
        guard panel.isOpen else { return }
        closedAt = ProcessInfo.processInfo.systemUptime
        panel.close()
    }

    /// A sheet with a folded corner and a little grain.
    private static func icon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let sheet = NSBezierPath()
            sheet.move(to: NSPoint(x: 3.75, y: 2.25))
            sheet.line(to: NSPoint(x: 14.25, y: 2.25))
            sheet.line(to: NSPoint(x: 14.25, y: 11.25))
            sheet.line(to: NSPoint(x: 9.75, y: 15.75))
            sheet.line(to: NSPoint(x: 3.75, y: 15.75))
            sheet.close()
            sheet.move(to: NSPoint(x: 9.75, y: 15.75))
            sheet.line(to: NSPoint(x: 9.75, y: 11.25))
            sheet.line(to: NSPoint(x: 14.25, y: 11.25))
            sheet.lineWidth = 1.4
            sheet.lineJoinStyle = .round
            sheet.stroke()
            for (x, y) in [(6.2, 5.0), (8.8, 5.8), (11.6, 4.9), (6.8, 8.2), (10.2, 8.5)] {
                NSBezierPath(ovalIn: NSRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Matte Desk"
        return image
    }
}
