// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "iCloudToOutlookContactSync",
    platforms: [.macOS(.v13)],
    targets: [
        // Pure logic with no system access, so it can be unit tested.
        .target(name: "ContactSyncCore"),
        .executableTarget(name: "iCloudToOutlookContactSync", dependencies: ["ContactSyncCore"]),
        .testTarget(name: "ContactSyncCoreTests", dependencies: ["ContactSyncCore"]),
    ]
)
