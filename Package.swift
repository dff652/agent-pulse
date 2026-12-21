// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgentPulse",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "AgentPulseCore", targets: ["AgentPulseCore"]),
        .executable(name: "AgentPulseApp", targets: ["AgentPulseApp"]),
        .executable(name: "agent-pulse", targets: ["AgentPulseCLI"]),
        .executable(name: "agent-pulse-tests", targets: ["AgentPulseTests"]),
    ],
    targets: [
        .target(
            name: "AgentPulseCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreServices"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "AgentPulseApp",
            dependencies: ["AgentPulseCore"],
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
            name: "AgentPulseCLI",
            dependencies: ["AgentPulseCore"]
        ),
        .executableTarget(
            name: "AgentPulseTests",
            dependencies: ["AgentPulseCore"]
        ),
    ]
)
