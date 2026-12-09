// swift-tools-version: 6.2
// The app's Rust core, rho-mobile-core, as a Swift package: the
// XCFramework and its UniFFI bindings, both written by
// scripts/build-xcframework.sh (neither is checked in).

import PackageDescription

let package = Package(
    name: "RhoMobileCore",
    platforms: [.iOS(.v26)],
    products: [
        .library(name: "RhoMobileCore", targets: ["RhoMobileCore"]),
    ],
    targets: [
        .binaryTarget(name: "RhoMobileCoreFFI", path: "RhoMobileCore.xcframework"),
        .target(
            name: "RhoMobileCore",
            dependencies: ["RhoMobileCoreFFI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
