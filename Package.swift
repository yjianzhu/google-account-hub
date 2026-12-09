// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GoogleAccountHub",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "GoogleAccountHubCore",
            targets: ["GoogleAccountHubCore"]
        ),
        .executable(
            name: "gahub-phase0",
            targets: ["GoogleAccountHubCLI"]
        ),
        .executable(
            name: "gahub-test",
            targets: ["GoogleAccountHubSelfTest"]
        ),
    ],
    targets: [
        .target(
            name: "GoogleAccountHubCore",
            path: "Sources/GoogleAccountHubCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .executableTarget(
            name: "GoogleAccountHubCLI",
            dependencies: ["GoogleAccountHubCore"],
            path: "Sources/GoogleAccountHubCLI",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .executableTarget(
            name: "GoogleAccountHubSelfTest",
            dependencies: ["GoogleAccountHubCore"],
            path: "Sources/GoogleAccountHubSelfTest",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "GoogleAccountHubCoreTests",
            dependencies: ["GoogleAccountHubCore"],
            path: "Tests/GoogleAccountHubCoreTests",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
    ]
)
