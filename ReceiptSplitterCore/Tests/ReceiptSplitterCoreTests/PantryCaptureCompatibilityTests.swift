import XCTest
@testable import ReceiptSplitterCore

/// 采集层的两条保证：
/// 1. 新存的字段（`weight` / `rawTextLines`）能原样往返；
/// 2. **加字段之前存的老数据仍然读得进**——账本是一个整块 snapshot，
///    某一条解不开就是整本打不开，这条比什么都重要。
final class PantryCaptureCompatibilityTests: XCTestCase {

    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    // MARK: - 往返

    func testReceiptItemWeightRoundTrips() throws {
        let item = ReceiptItem(
            id: UUID(), receiptId: UUID(), name: "波斯黄瓜", quantity: 1,
            amountMinor: 38, sourceLineReference: "ERSIAN CUCUMBER 0.38 -A",
            weight: PackSize(value: 0.64, unit: .lb)
        )
        XCTAssertEqual(try roundTrip(item).weight, PackSize(value: 0.64, unit: .lb))
    }

    func testReceiptRawTextLinesRoundTrips() throws {
        let rows = ["ERSIAN CUCUMBER 0.38 -A", "0.64 LB $0.59/LB", "SPINACH 1.29"]
        let receipt = Receipt(
            id: UUID(), merchantName: "HAWAII SUPERMARKET", date: Date(), currency: .usd,
            payerPersonId: UUID(), source: .photo, rawTotalMinor: 2630, taxMinor: 0,
            tipMinor: 0, discountMinor: 0, rawOCRLayout: nil,
            createdAt: Date(), updatedAt: Date(), rawTextLines: rows
        )
        XCTAssertEqual(try roundTrip(receipt).rawTextLines, rows)
    }

    // MARK: - 老数据读得进

    /// 加 `weight` 之前存的商品行。
    func testLegacyReceiptItemWithoutWeightDecodes() throws {
        let json = """
        {"id":"\(UUID().uuidString)","receiptId":"\(UUID().uuidString)","name":"菠菜",
         "quantity":1,"amountMinor":129,"sourceLineReference":"SPINACH 1.29",
         "taxMinor":0,"crvMinor":0}
        """
        let item = try JSONDecoder().decode(ReceiptItem.self, from: Data(json.utf8))
        XCTAssertNil(item.weight)
        XCTAssertEqual(item.amountMinor, 129)
    }

    /// 加 `rawTextLines` 之前存的小票。
    func testLegacyReceiptWithoutRawTextLinesDecodes() throws {
        let json = """
        {"id":"\(UUID().uuidString)","merchantName":"HAWAII SUPERMARKET","date":774000000,
         "currency":"USD","payerPersonId":"\(UUID().uuidString)","source":"photo",
         "rawTotalMinor":2630,"taxMinor":0,"tipMinor":0,"discountMinor":0,
         "createdAt":774000000,"updatedAt":774000000}
        """
        let receipt = try JSONDecoder().decode(Receipt.self, from: Data(json.utf8))
        XCTAssertNil(receipt.rawTextLines)
        XCTAssertNil(receipt.rawOCRLayout)
        XCTAssertEqual(receipt.rawTotalMinor, 2630)
    }

    func testLegacyParsedReceiptItemWithoutWeightDecodes() throws {
        let json = """
        {"name":"菠菜","quantity":1,"amountMinor":129,"sourceLine":"SPINACH 1.29",
         "isTaxable":false,"taxMinor":0,"crvMinor":0}
        """
        let item = try JSONDecoder().decode(ParsedReceiptItem.self, from: Data(json.utf8))
        XCTAssertNil(item.weight)
        XCTAssertEqual(item.name, "菠菜")
    }

    /// 坏掉的 weight 不能把整条记录带崩——宁可当没有重量。
    func testMalformedWeightDegradesToNil() throws {
        let json = """
        {"id":"\(UUID().uuidString)","receiptId":"\(UUID().uuidString)","name":"菠菜",
         "quantity":1,"amountMinor":129,"sourceLineReference":null,
         "taxMinor":0,"crvMinor":0,"weight":{"value":"绿","unit":"furlong"}}
        """
        let item = try JSONDecoder().decode(ReceiptItem.self, from: Data(json.utf8))
        XCTAssertNil(item.weight)
    }
}
