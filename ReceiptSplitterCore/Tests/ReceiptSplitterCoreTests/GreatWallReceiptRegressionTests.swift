import XCTest
@testable import ReceiptSplitterCore

/// 长城超市真实 dump 的 normalizer 快照。Characterization test 只钉住
/// 能从 OCR 文本直接证明的恢复；其他错误继续保留为 totalMismatch 交给校对页。
///
/// 每条断言旁边注明：当前数字为什么是错的、正确值应该是多少。
final class GreatWallReceiptRegressionTests: XCTestCase {
    func testFile1NormalizerSnapshot() {
        // file1 的四行 CRV 文本能直接读出 10+10+20+5=45。末行票面真值
        // 是 15，但 OCR 只留下 "S0.05 CRV"，所以不猜缺失的 10。Tax 与假 discount 也保持原样。
        assertSnapshot(
            GreatWallReceiptFixtures.file1,
            itemTotal: 6517,   // 6472 + 有文本证据的 CRV 45；仍比真值 6527 少 10
            tax: 0,            // 错：应为 29
            discount: 600,     // 错：应为 0（You Saved / Disc. 行是已含在行价里的省钱提示）
            crv: 45,           // 10+10+20+5；不把 OCR 的 5 猜成票面真值 15
            delta: -639        // 6517+0-600-6556；折叠后仍不对平是可见、可接受的
        )
    }

    func testFile2NormalizerSnapshot() {
        // file2 读到了 Tax $0.29，可乐 CRV 被误读成 $0.16 且已折入。
        // 按商品跳过这一笔，另外三行独立恢复 10+10+20=40。
        // 金港菜 OCR 成 $4.57（应为 $4.51），菠菜金额挂到了上一行 "14-12"。
        assertSnapshot(
            GreatWallReceiptFixtures.file2,
            itemTotal: 6534,   // 6494 + 新恢复的 CRV 40；其他 OCR 错误仍在
            tax: 29,           // 对：票面 Tax $0.29
            discount: 600,     // 错：应为 0
            crv: 56,           // 既有误读 16 + 文本证据 40；不为凑真值 55 篡改
            delta: -593        // 6534+29-600-6556；保留 mismatch 暴露其他错误
        )
    }

    /// 对账差 = items合计 + tax + tip - discount - total。负值表示算出来比票面 Total 少。
    private func assertSnapshot(
        _ fixture: GreatWallReceiptFixture,
        itemTotal: Int,
        tax: Int,
        discount: Int,
        crv: Int,
        delta: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let out = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(
            fixture.parsed,
            ocrTextLines: fixture.composedRows
        )
        let actualItemTotal = out.items.reduce(0) { $0 + $1.amountMinor }
        let actualCRV = out.items.reduce(0) { $0 + $1.crvMinor }
        let actualDelta = actualItemTotal + out.taxMinor + out.tipMinor - out.discountMinor - out.totalMinor

        XCTAssertEqual(actualItemTotal, itemTotal, "items 合计", file: file, line: line)
        XCTAssertEqual(out.taxMinor, tax, "taxMinor", file: file, line: line)
        XCTAssertEqual(out.discountMinor, discount, "discountMinor", file: file, line: line)
        XCTAssertEqual(actualCRV, crv, "crv 合计", file: file, line: line)
        XCTAssertEqual(actualDelta, delta, "对账差", file: file, line: line)
    }
}
