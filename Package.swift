// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "AlleyCat",
    platforms: [
        .macOS(.v27)
    ],
    products: [
        .library(
            name: "AlleyCatEngine",
            targets: ["AlleyCatEngine"]
        ),
        .executable(
            name: "AlleyCat",
            targets: ["AlleyCat"]
        )
    ],
    targets: [
        .target(
            name: "CAlleyCatCore",
            path: "src",
            exclude: [
                "app/main.c",
                "app/test_main.c"
            ],
            sources: [
                "cpu",
                "pc",
                "game",
                "app/game_file.c",
                "app/png_write.c",
                "macos_bridge"
            ],
            publicHeadersPath: "macos_bridge/include",
            cSettings: [
                .define("CAT_RELEASE"),
                .headerSearchPath("cpu"),
                .headerSearchPath("pc"),
                .headerSearchPath("game"),
                .headerSearchPath("app"),
                .unsafeFlags(["-Wno-unused-label", "-Wno-unused-variable"])
            ]
        ),
        .target(
            name: "AlleyCatEngine",
            dependencies: ["CAlleyCatCore"],
            path: "macos/Sources/AlleyCatEngine",
            resources: [
                .process("Shaders")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("AppKit"),
                .linkedFramework("AVFAudio"),
                .linkedFramework("GameController"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("StateReporting"),
                .linkedFramework("OSLog")
            ]
        ),
        .executableTarget(
            name: "AlleyCat",
            dependencies: ["AlleyCatEngine"],
            path: "macos/Sources/AlleyCatApp",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Metal"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("AVFAudio"),
                .linkedFramework("GameController"),
                .linkedFramework("StateReporting")
            ]
        ),
        .testTarget(
            name: "AlleyCatMacOSTests",
            dependencies: ["AlleyCatEngine", "CAlleyCatCore"],
            path: "macos/Tests/AlleyCatMacOSTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
