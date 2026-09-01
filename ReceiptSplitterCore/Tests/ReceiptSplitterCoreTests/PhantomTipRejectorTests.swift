import XCTest
@testable import ReceiptSplitterCore

/// 行文本取自真实小票（Costco Monterey Park #1318，透视没矫正干净那张）。
final class PhantomTipRejectorTests: XCTestCase {

    private func receipt(tipMinor: Int, totalMinor: Int = 13386) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: "COSTCO EWHOESALE", dateISO8601: "2026-08-22", currency: .usd,
            items: [ParsedReceiptItem(name: "KS WATER GAL", quantity: 1,
                                      amountMinor: 549, sourceLine: "931484 KS WATER GAL 5.49")],
            taxMinor: 0, tipMinor: tipMinor, discountMinor: 0, totalMinor: totalMinor,
            unassignedAmountLines: []
        )
    }

    /// Costco 那张的真实行：印着 TAX 0.00，通篇没有任何小费字样，
    /// 模型却报了 $2.40——那是被串行抢走价格的商品的钱。
    private let costcoRows = [
        "931484 KS WATER GAL 5.49",
        "E CA REDEMP VA 0.60",
        "E 9900000000 5.49",
        "SUBTOTAL 133.86",
        "TAX 0.00",
        "**** TOTAL k3. 86",
        "EFT/Deb it 133.86",
        "TOTAL NUMBER OF ITEMS SOLD- 12"
    ]

    func testPhantomTipClearedWhenReceiptNeverMentionsTip() {
        let cleaned = PhantomTipRejector.rejectingPhantomTip(receipt(tipMinor: 240),
                                                             ocrTextLines: costcoRows)
        XCTAssertEqual(cleaned.tipMinor, 0)
    }

    /// 钱不能凭空消失：记进未归属行，校对页要能显示出来。
    func testClearedAmountSurfacesAsUnassigned() {
        let cleaned = PhantomTipRejector.rejectingPhantomTip(receipt(tipMinor: 240),
                                                             ocrTextLines: costcoRows)
        XCTAssertEqual(cleaned.unassignedAmountLines.count, 1)
        XCTAssertTrue(cleaned.unassignedAmountLines[0].contains("2.40"))
    }

    /// 票面真印了小费就不能动——这才是判据：看纸面证据，不看商家类型。
    func testRealTipKept() {
        let diningRows = ["PAD THAI 16.00", "Subtotal 16.00", "Gratuity 3.20", "TOTAL 19.20"]
        XCTAssertEqual(PhantomTipRejector.rejectingPhantomTip(receipt(tipMinor: 320),
                                                              ocrTextLines: diningRows).tipMinor, 320)
    }

    func testServiceChargeCountsAsTip() {
        let rows = ["茶位 4.00", "服务费 12.00", "合计 116.00"]
        XCTAssertEqual(PhantomTipRejector.rejectingPhantomTip(receipt(tipMinor: 1200),
                                                              ocrTextLines: rows).tipMinor, 1200)
        XCTAssertEqual(PhantomTipRejector.rejectingPhantomTip(receipt(tipMinor: 1200),
                                                              ocrTextLines: ["SERVICE CHARGE 12.00"]).tipMinor, 1200)
    }

    /// 本来就没有小费的票原样返回，不该凭空多出未归属行。
    func testZeroTipUntouched() {
        let original = receipt(tipMinor: 0)
        XCTAssertEqual(PhantomTipRejector.rejectingPhantomTip(original, ocrTextLines: costcoRows), original)
    }

    func testEmptyOCRLinesStillClearsTip() {
        // 拿不到原文时无法证明票面有小费，按「没有」处理——
        // 宁可暴露成对不上，也不要把窟窿藏进小费。
        XCTAssertEqual(PhantomTipRejector.rejectingPhantomTip(receipt(tipMinor: 240),
                                                              ocrTextLines: []).tipMinor, 0)
    }

    func testKeywordDetection() {
        XCTAssertTrue(PhantomTipRejector.mentionsTip(in: ["TIP: 5.00"]))
        XCTAssertTrue(PhantomTipRejector.mentionsTip(in: ["Auto Grat 18%"]))
        XCTAssertFalse(PhantomTipRejector.mentionsTip(in: costcoRows))
    }
}
