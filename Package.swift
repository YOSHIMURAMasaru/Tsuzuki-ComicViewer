// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Tsuzuki", platforms: [.macOS(.v13)], products: [.executable(name: "Tsuzuki", targets: ["Tsuzuki"])], targets: [
    .target(name: "ArchiveBridge", linkerSettings: [.linkedLibrary("archive")]),
    .target(name: "ReaderCore", dependencies: ["ArchiveBridge"]),
    .executableTarget(name: "Tsuzuki", dependencies: ["ReaderCore"]),
    .executableTarget(name: "ReaderCoreChecks", dependencies: ["ReaderCore"], path: "Tests/ReaderCoreTests")
])
