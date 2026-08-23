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
        // Dev-only macOS diagnostic: runs the on-device Vision pipeline against a
        // receipt image and prints the raw OCR boxes + the rows OCRRowComposer
        // produces, so we can tell whether 串行 happens at the compose layer (A)
        // or downstream in the model (B). Not part of the shipped library.
        .executableTarget(
            name: "ReceiptOCRDiag",
            dependencies: ["ReceiptSplitterCore"]
        ),
        .testTarget(
            name: "ReceiptSplitterCoreTests",
            dependencies: ["ReceiptSplitterCore"]
        )
    ]
)
