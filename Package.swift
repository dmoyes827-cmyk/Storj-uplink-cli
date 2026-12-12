// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StorjBucketBrowser",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "StorjBucketCore", targets: ["StorjBucketCore"]),
        .executable(name: "StorjBucketBrowser", targets: ["StorjBucketBrowser"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.2.0")
    ],
    targets: [
        .target(
            name: "StorjBucketCore",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto")
            ]
        ),
        .executableTarget(
            name: "StorjBucketBrowser",
            dependencies: ["StorjBucketCore"]
        ),
        .testTarget(
            name: "StorjBucketCoreTests",
            dependencies: ["StorjBucketCore"]
        )
    ]
)
