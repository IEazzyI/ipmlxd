// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "IPMLXDFormatter",
    platforms: [.iOS(.v17)],
    products: [.library(name: "IPMLXDFormatter", type: .dynamic, targets: ["IPMLXDFormatter"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-format.git", exact: "604.0.0")],
    targets: [.target(name: "IPMLXDFormatter", dependencies: [.product(name: "SwiftFormat", package: "swift-format")])]
)
