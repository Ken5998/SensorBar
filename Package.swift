// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SensorBar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SensorBar", targets: ["SensorBar"]),
        .library(name: "PRTGKit", targets: ["PRTGKit"]),
    ],
    targets: [
        // Pure Foundation client for the PRTG HTTP API. No UI code, unit tested.
        .target(name: "PRTGKit"),
        // The menu bar app (AppKit + SwiftUI).
        .executableTarget(name: "SensorBar", dependencies: ["PRTGKit"]),
        .testTarget(name: "PRTGKitTests", dependencies: ["PRTGKit"]),
    ]
)
