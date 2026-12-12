// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Hopgrid",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HopgridCore", targets: ["HopgridCore"]),
        .executable(name: "HopgridFree", targets: ["HopgridFree"])
    ],
    targets: [
        .target(name: "HopgridCore", resources: [.process("Resources")]),
        .executableTarget(name: "HopgridFree", dependencies: ["HopgridCore"])
    ]
)
