// swift-tools-version: 5.8

import PackageDescription

let package = Package(
    name: "SShell",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SShell", targets: ["SShell"])
    ],
    targets: [
        .executableTarget(name: "SShell")
    ]
)
