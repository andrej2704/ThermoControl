// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "ThermoControl",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "ThermoControlCore",
            path: "Sources/ThermoControlCore",
            linkerSettings: [
                .linkedFramework("Metal"),
            ]
        ),
        .executableTarget(
            name: "thermocontrol",
            dependencies: [
                "ThermoControlCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/thermocontrol"
        ),
        .executableTarget(
            name: "ThermoControlApp",
            dependencies: ["ThermoControlCore"],
            path: "Sources/ThermoControlApp"
        ),
        .testTarget(
            name: "ThermoControlTests",
            dependencies: ["ThermoControlCore", "ThermoControlApp"],
            path: "Tests/ThermoControlTests"
        ),
    ]
)
