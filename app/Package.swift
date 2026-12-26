// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClawRouter",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "ClawRouter", swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("BareSlashRegexLiterals")]),
        .testTarget(name: "ClawRouterTests", dependencies: ["ClawRouter"], swiftSettings: [.swiftLanguageMode(.v5), .enableUpcomingFeature("BareSlashRegexLiterals")]),
    ]
)
