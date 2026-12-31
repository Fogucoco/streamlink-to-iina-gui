// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "StreamlinkToIINA",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.0")],
    targets: [
        .target(name: "StreamCore", swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
        .executableTarget(
            name: "StreamlinkToIINA",
            dependencies: ["StreamCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "StreamCoreTests", dependencies: ["StreamCore"]),
    ]
)
