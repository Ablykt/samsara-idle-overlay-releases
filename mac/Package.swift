// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SamsaraIdleOverlayMac",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SamsaraIdleOverlay", targets: ["SamsaraIdleOverlayMac"]),
    ],
    targets: [
        // Platform-neutral logic ported from the Windows app: Samsara feed,
        // idle/stop tracking, yard rules, overlay presentation and alert text.
        .target(name: "OverlayCore"),
        // AppKit/SwiftUI shell: menu bar item, floating overlay, notifications.
        .executableTarget(name: "SamsaraIdleOverlayMac", dependencies: ["OverlayCore"]),
        .testTarget(name: "OverlayCoreTests", dependencies: ["OverlayCore"]),
    ]
)
