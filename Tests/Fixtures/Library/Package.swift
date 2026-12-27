// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Library", defaultLocalization: "en",
    platforms: [.iOS(.v17),.macOS(.v13)],
    products: [.library(name: "LocalExample", targets: ["LocalExample"])],
    targets: [
        .target(name: "LocalExample", resources: [.process("en.lproj")]),
        .testTarget(name: "LocalExampleTests", dependencies: ["LocalExample"])
    ])
