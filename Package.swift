// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HomeDrop",
    platforms: [.iOS(.v17)],
    products: [.library(name: "HomeDrop", targets: ["HomeDrop"])],
    targets: [
        .target(name: "HomeDrop"),
        .testTarget(name: "HomeDropTests", dependencies: ["HomeDrop"]),
    ]
)
