// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Brim",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Brim", targets: ["Brim"])],
    targets: [.executableTarget(name: "Brim", resources: [.copy("Resources")])],
    swiftLanguageVersions: [.v5]
)
