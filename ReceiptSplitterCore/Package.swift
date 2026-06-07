// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReceiptSplitterCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "ReceiptSplitterCore", targets: ["ReceiptSplitterCore"])
    ],
    targets: [
        .target(name: "ReceiptSplitterCore"),
        .testTarget(
            name: "ReceiptSplitterCoreTests",
            dependencies: ["ReceiptSplitterCore"]
        )
    ]
)
