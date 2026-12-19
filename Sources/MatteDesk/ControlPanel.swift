import AppKit
import SwiftUI

/// The window that holds the controls. NSPopover is not used because on macOS 27 it opens upward
/// from the menu bar, off the top of the screen. This one is always placed below the icon, inside
/// the screen, and above the texture so the controls stay clean.
@MainActor
final class ControlPanel: NSPanel {
    static let gap: CGFloat = 6, margin: CGFloat = 8
    private(set) var isOpen = false

    override var canBecomeKey: Bool { true }

    init<Content: View>(content: Content) {
        super.init(contentRect: NSRect(origin: .zero, size: PopoverView.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let host = NSHostingView(rootView: content
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line, lineWidth: 1)))
        host.sizingOptions = []
        contentView = host
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true
        title = "Matte Desk"
    }

    /// Centered under the icon, then pushed inside the visible part of the icon's screen.
    /// `icon` is nil when macOS has hidden the icon; the panel then opens at the top right.
    static func place(size: NSSize, icon: NSRect?, visible: NSRect) -> NSRect {
        let top = min(visible.maxY, icon?.minY ?? visible.maxY) - gap
        let height = min(size.height, top - visible.minY - margin)
        let x = icon.map { $0.midX - size.width / 2 } ?? .infinity
        let left = max(visible.minX + margin, min(x, visible.maxX - size.width - margin))
        return NSRect(x: left.rounded(), y: (top - height).rounded(), width: size.width, height: height.rounded(.down))
    }

    func open(below button: NSStatusBarButton?) {
        var icon: NSRect?, screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let window = button?.window, window.frame.width > 0,
           let home = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: window.frame.midX, y: window.frame.midY)) }) {
            icon = window.frame
            screen = home
        }
        guard let screen else { return }
        setFrame(Self.place(size: PopoverView.size, icon: icon, visible: screen.visibleFrame), display: true)
        isOpen = true
        alphaValue = 0
        orderFrontRegardless()
        FixedSpace.shared?.hold([self])
        makeKey()
        fade(to: 1, 0.12)
        log.notice("controls opened at \(NSStringFromRect(self.frame), privacy: .public) visible=\(NSStringFromRect(screen.visibleFrame), privacy: .public)")
    }

    override func close() {
        guard isOpen else { return }
        isOpen = false
        fade(to: 0, 0.1)
        // A timer, not the animation's completion handler, so the panel always leaves the screen
        // even if macOS delays or drops the animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            MainActor.assumeIsolated { if let self, !self.isOpen { self.orderOut(nil) } }
        }
    }

    private func fade(to alpha: CGFloat, _ duration: Double) {
        NSAnimationContext.runAnimationGroup { $0.duration = duration; animator().alphaValue = alpha }
    }
}
