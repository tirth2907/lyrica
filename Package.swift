// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lyrica",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Lyrica", targets: ["Lyrica"])
    ],
    targets: [
        .executableTarget(
            name: "Lyrica",
            path: "Sources/Lyrica",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreImage"),
                .linkedFramework("IOKit"),
                .linkedFramework("Network"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "LyricaTests",
            dependencies: ["Lyrica"],
            path: "Tests/LyricaTests"
        )
    ]
)
