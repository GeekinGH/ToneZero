// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ToneCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "ToneCore", targets: ["ToneCore"])
    ],
    targets: [
        .target(name: "ToneCore"),
        .testTarget(
            name: "ToneCoreTests",
            dependencies: ["ToneCore"],
            resources: [.copy("Resources")]
        )
    ]
)
