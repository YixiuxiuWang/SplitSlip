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

    func testReceiptDecodesWithoutCategoryAsNilAndRoundTripsWithCategory() throws {
        // A receipt JSON encoded before categories existed has no "category" key.
        let legacyJSON = Data("""
        {
            "id": "00000000-0000-0000-0000-0000000000AA",
            "merchantName": "Costco",
            "date": 1000,
            "currency": "USD",
            "payerPersonId": "00000000-0000-0000-0000-0000000000BB",
            "source": "manual",
            "rawTotalMinor": 500,
            "taxMinor": 0,
            "tipMinor": 0,
            "discountMinor": 0,
            "createdAt": 1000,
            "updatedAt": 1000
        }
        """.utf8)

        let decoded = try JSONDecoder().decode(Receipt.self, from: legacyJSON)
        XCTAssertNil(decoded.category, "缺少 category 的旧数据应解码为 nil")

        var withCategory = decoded
        withCategory.category = .dining
        let reDecoded = try JSONDecoder().decode(Receipt.self, from: JSONEncoder().encode(withCategory))
        XCTAssertEqual(reDecoded.category, .dining)
    }

    func testReceiptSourceRecurringRoundTripsAndLegacySourcesStillDecode() throws {
        let encoded = try JSONEncoder().encode(ReceiptSource.recurring)
        XCTAssertEqual(String(data: encoded, encoding: .utf8), "\"recurring\"")
        XCTAssertEqual(try JSONDecoder().decode(ReceiptSource.self, from: encoded), .recurring)

        for raw in ["photo", "upload", "manual"] {
            let decoded = try JSONDecoder().decode(
                ReceiptSource.self,
                from: Data("\"\(raw)\"".utf8)
            )
            XCTAssertEqual(decoded.rawValue, raw)
        }
    }
}
