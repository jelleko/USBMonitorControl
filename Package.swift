// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "USBMonitorControlMac",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "USBMonitorControlMac", targets: ["USBMonitorControlMac"])
    ],
    targets: [
        .executableTarget(
            name: "USBMonitorControlMac",
            path: "Sources/USBMonitorControlMac",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("AppKit")]
        )
    ]
)
