// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Agency",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [.executable(name: "Agency", targets: ["Agency"])],
    targets: [
        .executableTarget(name: "Agency", resources: [.process("Backdrop")]),
        .testTarget(name: "AgencyTests", dependencies: ["Agency"])
    ]
)
