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
            dependencies: ["PaperlessCore"],
            path: "Sources/PaperlessMac",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Quartz"),
                .linkedFramework("Security"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ImageIO")
            ]
        ),
        .testTarget(
            name: "PaperlessCoreTests",
            dependencies: ["PaperlessCore"],
            path: "Tests/PaperlessCoreTests"
        )
    ]
)
