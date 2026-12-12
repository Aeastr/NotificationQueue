// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NotificationQueue",
    platforms: [
        .iOS(.v16),
        .macCatalyst(.v16),
        .macOS(.v13),
        .watchOS(.v9),
        .tvOS(.v16),
        .visionOS(.v1)
    ],
    products: [
        .library(name: "NotificationQueue", targets: ["NotificationQueue"]),
        .library(name: "NotificationQueueCloudKit", targets: ["NotificationQueueCloudKit"])
    ],
    targets: [
        .target(name: "NotificationQueue"),
        .target(name: "NotificationQueueCloudKit", dependencies: ["NotificationQueue"]),
        .testTarget(name: "NotificationQueueTests", dependencies: ["NotificationQueue"]),
        .testTarget(name: "NotificationQueueCloudKitTests", dependencies: ["NotificationQueueCloudKit", "NotificationQueue"])
    ]
)
