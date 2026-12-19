// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MatteDesk",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MatteDesk",
            path: "Sources/MatteDesk",
            linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("ServiceManagement")]
        )
    ]
)
