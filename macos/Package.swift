// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CareyClashMac",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "CareyClashShared", targets: ["CareyClashShared"]),
        .executable(name: "CareyClashDaemon", targets: ["CareyClashDaemon"]),
        .executable(name: "careyclash-cli", targets: ["CareyClashCli"]),
        .executable(name: "CareyClash", targets: ["CareyClashApp"])
    ],
    targets: [
        .target(
            name: "CareyClashShared",
            path: "Sources/CareyClashShared"
        ),
        .executableTarget(
            name: "CareyClashDaemon",
            dependencies: ["CareyClashShared"],
            path: "Sources/CareyClashDaemon"
        ),
        .executableTarget(
            name: "CareyClashCli",
            dependencies: ["CareyClashShared"],
            path: "Sources/CareyClashCli"
        ),
        .executableTarget(
            name: "CareyClashApp",
            dependencies: ["CareyClashShared"],
            path: "Sources/CareyClashApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("Network"),
                .linkedFramework("IOKit")
            ]
        )
    ]
)
