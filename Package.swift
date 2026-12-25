// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NextUp",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "NextUpCore"),
        .executableTarget(name: "NextUp", dependencies: ["NextUpCore"], swiftSettings: [.defaultIsolation(MainActor.self)]),
        .executableTarget(name: "nextup-check", dependencies: ["NextUpCore"]),
        .testTarget(name: "NextUpCoreTests", dependencies: ["NextUpCore"]),
    ]
)
