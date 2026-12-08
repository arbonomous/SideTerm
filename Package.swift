// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SideTerm",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SideTerm", targets: ["SideTerm"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0")
    ],
    targets: [
        .executableTarget(
            name: "SideTerm",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")
            ],
            path: "Sources/SideTerm"
        )
    ]
)
