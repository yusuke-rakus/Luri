// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Lume",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Lume", targets: ["Lume"])],
    targets: [
        .target(name: "LumeCore", path: "Lume", exclude: ["App", "Features"]),
        .executableTarget(name: "Lume", dependencies: ["LumeCore"], path: "Lume",
                          exclude: ["AI", "Domain", "Imaging", "Infrastructure", "App/Info.plist"]),
        .testTarget(name: "LumeTests", dependencies: ["LumeCore", "Lume"], path: "LumeTests"),
    ]
)
