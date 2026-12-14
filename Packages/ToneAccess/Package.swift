// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ToneAccess",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "ToneAccess", targets: ["ToneAccess"])
    ],
    dependencies: [
        .package(path: "../ToneCore")
    ],
    targets: [
        // Verbatim GPL-3.0 Objective-C shim from Facet (based on hotd0g by
        // Simon Münch). Kept as its own C target because SwiftPM rejects mixed
        // Swift/ObjC sources in one target. Do not edit Hotd0gShim.m; when
        // upstream updates, replace it byte-for-byte.
        .target(
            name: "Hotd0gShimC",
            publicHeadersPath: "include",
            cSettings: [.headerSearchPath("include")]
        ),
        .target(
            name: "ToneAccess",
            dependencies: [
                .product(name: "ToneCore", package: "ToneCore"),
                // The shim only compiles under the iOS SDK: on macOS the
                // Objective-C `resume` selector is ambiguous, so keep the C
                // target iOS-only and exclude its call sites on macOS. The
                // adapter's pure mapping logic stays testable on the Mac.
                .target(name: "Hotd0gShimC", condition: .when(platforms: [.iOS]))
            ]
        ),
        .testTarget(
            name: "ToneAccessTests",
            dependencies: [
                "ToneAccess",
                .product(name: "ToneCore", package: "ToneCore")
            ]
        )
    ]
)
