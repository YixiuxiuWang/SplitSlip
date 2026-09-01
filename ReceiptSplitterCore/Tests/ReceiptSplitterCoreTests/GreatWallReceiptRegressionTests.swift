import XCTest
@testable import ReceiptSplitterCore

/// 长城超市真实 dump 的现状快照。Characterization test：如实钉住**现在这个错误行为**，
/// 不是钉住理想行为。下一条任务会来改这些期望值。
///
/// 每条断言旁边注明：当前数字为什么是错的、正确值应该是多少。
final class GreatWallReceiptRegressionTests: XCTestCase {
    func testFile1CurrentNormalizerSnapshot() {
        // file1 dump 没读到 Tax 行金额、CRV 全部掉在 unassigned、discount 误记 600。
        assertCurrentSnapshot(
            GreatWallReceiptFixtures.file1,
            itemTotal: 6472,   // 错：应为 6527（行价之和，含 4 笔 CRV 共 55）
            tax: 0,            // 错：应为 29
            discount: 600,     // 错：应为 0（You Saved / Disc. 行是已含在行价里的省钱提示）
            crv: 0,            // 错：应为 55（10+10+20+15）
            delta: -684        // 错：应为 0（6527+29-0=6556）
        )
    }

    func testFile2CurrentNormalizerSnapshot() {
        // file2 读到了 Tax $0.29，可乐 CRV 被误读成 $0.16 并已折入；其余 CRV 仍未折。
        // 金港菜 OCR 成 $4.57（应为 $4.51），菠菜金额挂到了上一行 "14-12"。
        assertCurrentSnapshot(
            GreatWallReceiptFixtures.file2,
            itemTotal: 6494,   // 错：应为 6527（当前 6494 = 错价金港菜 457 + 菠菜 0 挂到 14-12 + 可乐 310，且缺 10+10+20 三笔 CRV）
            tax: 29,           // 对：票面 Tax $0.29
            discount: 600,     // 错：应为 0
            crv: 16,           // 错：应为 55（当前只折了误读的可乐 CRV 16，应为 10+10+20+15）
            delta: -633        // 错：应为 0（6494+29-600-6556=-633）
        )
    }

    /// 对账差 = items合计 + tax + tip - discount - total。负值表示算出来比票面 Total 少。
    private func assertCurrentSnapshot(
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
