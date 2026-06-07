import XCTest
@testable import ReceiptSplitterCore

final class ReceiptModelTests: XCTestCase {
    func testReceiptKeepsCurrencyAndPayer() {
        let me = Person(id: UUID(), name: "我", themeColorHex: "#007AFF", isSelf: true, createdAt: .now)
        let receipt = Receipt(
            id: UUID(),
            merchantName: "Trader Joe's",
            date: Date(timeIntervalSince1970: 1000),
            currency: .usd,
            payerPersonId: me.id,
            source: .manual,
            rawTotalMinor: 1099,
            taxMinor: 99,
            tipMinor: 0,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: .now,
            updatedAt: .now
        )
        XCTAssertEqual(receipt.currency, .usd)
        XCTAssertEqual(receipt.payerPersonId, me.id)
    }
}
