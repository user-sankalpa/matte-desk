import AppKit

setvbuf(stdout, nil, _IOLBF, 0)

// Developer commands run and exit without touching saved settings. See README.md.
let arguments = Array(CommandLine.arguments.dropFirst())
if let flag = arguments.first, flag.hasPrefix("--") {
    exit(MainActor.assumeIsolated { DevTools.run(flag, Array(arguments.dropFirst())) })
}

if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) {
    print("Matte Desk is already running.")
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
