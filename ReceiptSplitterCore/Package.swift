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
        // Dev-only：读账本备份 JSON，统计同一商品跨小票能不能认出是同一个
        // （口粮/营养构想的 gate）。顺带报规格提取率和复购周期。不进 App。
        .executableTarget(
            name: "LedgerPantryDiag",
            dependencies: ["ReceiptSplitterCore"]
        ),
        .testTarget(
            name: "ReceiptSplitterCoreTests",
            dependencies: ["ReceiptSplitterCore"]
        )
    ]
)
