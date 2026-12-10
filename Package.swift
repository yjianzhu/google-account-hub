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
            name: "GoogleAccountHub",
            targets: ["GoogleAccountHubApp"]
        ),
        .executable(
            name: "gahub-bridge",
            targets: ["GoogleAccountHubBridge"]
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
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
    ],
    targets: [
        .target(
            name: "GoogleAccountHubCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Sources/GoogleAccountHubCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .executableTarget(
            name: "GoogleAccountHubApp",
            dependencies: [
                "GoogleAccountHubCore",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Sources/GoogleAccountHubApp",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .executableTarget(
            name: "GoogleAccountHubBridge",
            dependencies: [
                "GoogleAccountHubCore",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "Sources/GoogleAccountHubBridge",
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
            dependencies: [
                "GoogleAccountHubCore",
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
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
