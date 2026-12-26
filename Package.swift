// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PaperlessMac",
    defaultLocalization: "de",
    platforms: [
        .macOS(.v10_15)
    ],
    products: [
        .library(name: "PaperlessCore", targets: ["PaperlessCore"]),
        .executable(name: "PaperlessMac", targets: ["PaperlessMac"])
    ],
    targets: [
        // Updates from GitHub. 2.9.x is the last line of Sparkle that runs on macOS 10.15: 2.10 needs macOS 12.
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.9.6/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "8d5fb41d960b43f4a68aa14126bf62b098544ec8d191cdcc73eb14e63a8e7606"
        ),
        // Vendored libwebp decoder: macOS decodes WebP only from version 11 on.
        .target(
            name: "CWebPDecoder",
            path: "Sources/CWebPDecoder",
            exclude: ["COPYING", "PATENTS", "README.md"],
            cSettings: [.headerSearchPath(".")]
        ),
        .target(
            name: "PaperlessCore",
            dependencies: ["CWebPDecoder"],
            path: "Sources/PaperlessCore"
        ),
        .executableTarget(
            name: "PaperlessMac",
            dependencies: ["PaperlessCore", "Sparkle"],
            path: "Sources/PaperlessMac",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Quartz"),
                .linkedFramework("Security"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ImageIO"),
                // Where the app bundle has Sparkle.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "PaperlessCoreTests",
            dependencies: ["PaperlessCore"],
            path: "Tests/PaperlessCoreTests"
        )
    ]
)
