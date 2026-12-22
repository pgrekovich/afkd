// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "rc-tray",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.6"),
    ],
    targets: [
        .executableTarget(
            name: "RcTray",
            dependencies: ["SwiftTerm"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "RcTrayTests",
            dependencies: ["RcTray"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
