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
        .target(
            name: "PaperlessCore",
            path: "Sources/PaperlessCore"
        ),
        .executableTarget(
            name: "PaperlessMac",
            dependencies: ["PaperlessCore"],
            path: "Sources/PaperlessMac",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Security"),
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
