// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "afkd",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.6"),
    ],
    targets: [
        .executableTarget(
            name: "Afkd",
            dependencies: ["SwiftTerm"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "AfkdTests",
            dependencies: ["Afkd"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
