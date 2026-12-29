// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LURI",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "LURI", targets: ["LURI"])],
    targets: [
        .target(name: "LURICore", path: "LURI", exclude: ["App", "Features"]),
        .executableTarget(name: "LURI", dependencies: ["LURICore"], path: "LURI",
                          exclude: ["AI", "Domain", "Imaging", "Infrastructure", "App/Info.plist"],
                          linkerSettings: [
                              .unsafeFlags(["-Xlinker", "-interposable"], .when(configuration: .debug))
                          ]),
        .testTarget(name: "LURITests", dependencies: ["LURICore", "LURI"], path: "LURITests"),
    ]
)
