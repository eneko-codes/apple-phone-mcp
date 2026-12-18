// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-phone-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "PhoneMCPCore"),
        .executableTarget(
            name: "apple-phone-mcp",
            dependencies: ["PhoneMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "PhoneMCPCoreTests", dependencies: ["PhoneMCPCore"]),
    ]
)
