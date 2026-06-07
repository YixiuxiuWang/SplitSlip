import XCTest
@testable import ReceiptSplitterCore

final class ReceiptSplitterCoreTests: XCTestCase {
    func testPackageVersionIsAvailable() {
        XCTAssertEqual(ReceiptSplitterCore.version, "0.1.0")
    }
}
