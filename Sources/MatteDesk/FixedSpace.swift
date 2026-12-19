import AppKit

/// Holds the overlay still while the user swipes between desktops.
///
/// An ordinary window that joins all Spaces is still attached to the desktop being left during
/// the swipe, so it slides away and only returns when the animation ends. AppKit has no
/// setting for this (.stationary covers Mission Control only). The window server does: a separate
/// space shown above the user's desktops. Those calls are private, so each one is looked up at
/// run time. If any is missing, the overlay simply behaves like an ordinary window.
@MainActor
final class FixedSpace {
    static let shared: FixedSpace? = {
        let space = FixedSpace()
        if space == nil { log.error("fixed space unavailable, overlay will slide with the desktops") }
        return space
    }()

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    private let connection: Int32
    private let space: Int32
    private let add: Add

    private init?() {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW) else { return nil }
        func find<T>(_ name: String, _: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: T.self) } }
        guard let main = find("SLSMainConnectionID", MainConnection.self), let create = find("SLSSpaceCreate", Create.self),
              let setLevel = find("SLSSpaceSetAbsoluteLevel", SetLevel.self), let show = find("SLSShowSpaces", Show.self),
              let add = find("SLSSpaceAddWindowsAndRemoveFromSpaces", Add.self) else { return nil }
        connection = main()
        space = create(connection, 1, 0)
        self.add = add
        guard space != 0 else { return nil }
        // Just above the desktops (0), and below the password prompt (200) and lock screen (300).
        _ = setLevel(connection, space, 1)
        _ = show(connection, [space] as CFArray)
    }

    /// Ordering a window out and in can return it to the desktops, so call this after every show.
    func hold(_ windows: [NSWindow]) {
        let ids = windows.map(\.windowNumber).filter { $0 > 0 }
        guard !ids.isEmpty else { return }
        _ = add(connection, space, ids as CFArray, 7) // the return value is not a status code
    }
}
