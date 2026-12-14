// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ToneUseCases",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "ToneUseCases", targets: ["ToneUseCases"])
    ],
    dependencies: [
        .package(path: "../ToneCore"),
        .package(path: "../ToneAccess")
    ],
    targets: [
        .target(
            name: "ToneUseCases",
            dependencies: [
                .product(name: "ToneCore", package: "ToneCore"),
                .product(name: "ToneAccess", package: "ToneAccess")
            ]
        ),
        .testTarget(
            name: "ToneUseCasesTests",
            dependencies: [
                "ToneUseCases",
                .product(name: "ToneCore", package: "ToneCore"),
                .product(name: "ToneAccess", package: "ToneAccess")
            ]
        )
    ]
)
