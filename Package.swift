// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AntigravityConversations",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AntigravityCore",
            targets: ["AntigravityCore"]
        ),
        .executable(
            name: "AntigravityConversations",
            targets: ["AntigravityConversations"]
        )
    ],
    targets: [
        .target(
            name: "AntigravityCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "AntigravityConversations",
            dependencies: ["AntigravityCore"]
        ),
        .executableTarget(
            name: "AntigravityCoreTestRunner",
            dependencies: ["AntigravityCore"],
            path: "Tests/AntigravityCoreTests"
        )
    ]
)
