// swift-tools-version: 6.4
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

let package = Package(
    name: "Swift-YAML",
    // Apple floors match Swift-JSON. Linux and WASI need no platform entry.
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "YAML", targets: ["YAML"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ThorFuchs/Swift-JSON.git", "1.9.0"..<"1.11.0"),
    ],
    targets: [
        .target(
            name: "YAML",
            dependencies: [.product(name: "JSON", package: "Swift-JSON")]
        ),
        .testTarget(
            name: "YAMLTests",
            dependencies: ["YAML", .product(name: "JSON", package: "Swift-JSON")],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
