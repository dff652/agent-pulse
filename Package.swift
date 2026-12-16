// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgyPulse",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "AgyPulseCore", targets: ["AgyPulseCore"]),
        .executable(name: "AgyPulseApp", targets: ["AgyPulseApp"]),
        .executable(name: "agy-pulse", targets: ["AgyPulseCLI"]),
        .executable(name: "agy-pulse-tests", targets: ["AgyPulseTests"]),
    ],
    targets: [
        .target(
            name: "AgyPulseCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreServices"),
            ]
        ),
        .executableTarget(
            name: "AgyPulseApp",
            dependencies: ["AgyPulseCore"],
            resources: [
                .copy("Resources/dashboard.html"),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("WebKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .executableTarget(
            name: "AgyPulseCLI",
            dependencies: ["AgyPulseCore"]
        ),
        .executableTarget(
            name: "AgyPulseTests",
            dependencies: ["AgyPulseCore"]
        ),
    ]
)
