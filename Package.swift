// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MCPTunnel",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "MCPTunnel",
            targets: ["MCPTunnel"]
        ),
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "MCPTunnel",
            dependencies: [],
            path: "Sources/MCPTunnel"
        ),
    ]
)
