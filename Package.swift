// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PaperDrop",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PaperDrop", targets: ["PaperDrop"])
    ],
    targets: [
        .executableTarget(
            name: "PaperDrop",
            path: "Sources/PaperDrop",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("WebKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Vision"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
