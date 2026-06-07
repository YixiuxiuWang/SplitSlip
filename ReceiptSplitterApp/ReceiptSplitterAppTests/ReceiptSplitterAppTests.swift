import ReceiptSplitterCore
import XCTest

final class ReceiptSplitterAppTests: XCTestCase {
    func testReceiptSplitterCorePackageIsLinked() {
        XCTAssertEqual(ReceiptSplitterCore.version, "0.1.0")
    }
}
