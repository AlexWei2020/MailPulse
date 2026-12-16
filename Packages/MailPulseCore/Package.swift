// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MailPulseCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MailPulseCore",
            targets: ["MailPulseCore"]
        )
    ],
    targets: [
        .target(
            name: "MailPulseCore",
            path: "Sources/MailPulseCore"
        ),
        .testTarget(
            name: "MailPulseCoreTests",
            dependencies: ["MailPulseCore"],
            path: "Tests/MailPulseCoreTests"
        )
    ]
)
