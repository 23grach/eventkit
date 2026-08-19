// swift-tools-version: 6.4
import Foundation
import PackageDescription

var targets: [Target] = [
    .target(
        name: "AppleCore",
        linkerSettings: [
            .linkedFramework("EventKit"),
            .linkedFramework("CoreLocation")
        ]
    ),
    .executableTarget(name: "apple", dependencies: ["AppleCore"]),
    .executableTarget(name: "AppleCoreValidation", dependencies: ["AppleCore"])
]

// Command Line Tools do not ship the public XCTest framework. Keep the XCTest
// suite in the package for full Xcode environments, and use the validation
// executable on this CLT-only host.
if ProcessInfo.processInfo.environment["CODEX_APPLE_USE_XCTEST"] == "1" {
    targets.append(.testTarget(name: "AppleCoreTests", dependencies: ["AppleCore"]))
}

let package = Package(
    name: "AppleEventKitCLI",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "AppleCore", targets: ["AppleCore"]),
        .executable(name: "apple", targets: ["apple"]),
        .executable(name: "apple-validation", targets: ["AppleCoreValidation"])
    ],
    targets: targets,
    swiftLanguageModes: [.v5]
)
