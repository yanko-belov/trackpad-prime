// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TrackpadPrime",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "TrackpadPrime", targets: ["TrackpadPrime"])],
    targets: [
        .target(name: "TrackpadPrimeCore"),
        .target(name: "MultitouchBridge", publicHeadersPath: "include", linkerSettings: [.linkedFramework("CoreFoundation")]),
        .executableTarget(name: "TrackpadPrime", dependencies: ["TrackpadPrimeCore", "MultitouchBridge"], linkerSettings: [
            .linkedFramework("AppKit"), .linkedFramework("ApplicationServices"), .linkedFramework("CoreAudio"), .linkedFramework("IOKit")
        ]),
        .testTarget(name: "TrackpadPrimeCoreTests", dependencies: ["TrackpadPrimeCore"])
    ]
)
