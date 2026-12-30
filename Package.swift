// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "StreamlinkToIINA",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "StreamCore", swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
        .executableTarget(name: "StreamlinkToIINA", dependencies: ["StreamCore"]),
        .testTarget(name: "StreamCoreTests", dependencies: ["StreamCore"]),
    ]
)
