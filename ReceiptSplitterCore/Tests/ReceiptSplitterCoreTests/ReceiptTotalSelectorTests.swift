import XCTest
@testable import ReceiptSplitterCore

final class ReceiptTotalSelectorTests: XCTestCase {
    func testFile3ExplicitTotalOutranksFooterAmountAndReconcilesPostNormalizeSnapshot() throws {
        let fixture = GreatWallReceiptFixtures.file3
        XCTAssertEqual(fixture.composedRows.count, 57, "fixture 必须保留末尾 OCR 噪声，否则分片边界会变")
        XCTAssertEqual(fixture.composedRows[44], "Total: $65.56")
        XCTAssertEqual(fixture.composedRows[52], "AMOUNT: $66.56")
        XCTAssertEqual(fixture.parsed.totalMinor, 6656, "fixture 保留 dump 里 max 选错后的回归起点")

        let decision = ReceiptTotalSelector.select(
            composedRows: fixture.composedRows,
            candidates: [
                candidate(0, 1...12),
                candidate(0, 13...24),
                candidate(0, 25...36),
                candidate(6556, 37...48),
                candidate(6656, 49...57),
            ]
        )

        XCTAssertEqual(decision.selectedValueMinor, 6556)
        guard case let .preferredLabel(evidence) = decision.reason else {
            return XCTFail("应由明确 Total 标签胜出，实际原因：\(decision.reason)")
        }
        XCTAssertEqual(evidence.kind, .explicitTotal)
        XCTAssertEqual(evidence.rowNumber, 45, "Selector 使用 App 的 1-based 行号")
        XCTAssertEqual(evidence.rowText, "Total: $65.56")

        // dump 的 parsed 段已明确标成 post-normalize；这里只替换分片合并选错的 total。
        // 对账结果只是验证信号，从未传入 selector。
        var postNormalize = fixture.parsed
        postNormalize.totalMinor = try XCTUnwrap(decision.selectedValueMinor)
        let itemTotal = postNormalize.items.reduce(0) { $0 + $1.amountMinor }
        let delta = itemTotal + postNormalize.taxMinor + postNormalize.tipMinor
            - postNormalize.discountMinor - postNormalize.totalMinor
        XCTAssertEqual(itemTotal, 6527)
        XCTAssertEqual(postNormalize.taxMinor, 29)
        XCTAssertEqual(postNormalize.totalMinor, 6556)
        XCTAssertEqual(delta, 0)
    }

    func testOnlyAmountLineStillSuppliesTheTotal() {
        let decision = ReceiptTotalSelector.select(
            composedRows: [
                "DEBIT SALE",
                "VISA ************0888",
                "AMOUNT: $66.56",
                "Thank You",
            ],
            candidates: [
                candidate(0, 1...2),
                candidate(6656, 3...4),
            ]
        )

        XCTAssertEqual(decision.selectedValueMinor, 6656)
        XCTAssertEqual(decision.reason, .singlePositiveValue)
    }

    func testConflictingExplicitTotalsStayUnresolved() {
        let decision = ReceiptTotalSelector.select(
            composedRows: ["Total: $10.00", "Balance Due: $11.00"],
            candidates: [candidate(1000, 1...1), candidate(1100, 2...2)]
        )

        XCTAssertNil(decision.selectedValueMinor)
        XCTAssertEqual(
            decision.reason,
            .conflictingCandidates(labelKind: .explicitTotal, valuesMinor: [1000, 1100])
        )
    }

    func testConflictingPaymentLabelsStayUnresolved() {
        let decision = ReceiptTotalSelector.select(
            composedRows: ["Payment: $10.00", "AMOUNT: $11.00"],
            candidates: [candidate(1000, 1...1), candidate(1100, 2...2)]
        )

        XCTAssertNil(decision.selectedValueMinor)
        XCTAssertEqual(
            decision.reason,
            .conflictingCandidates(labelKind: .payment, valuesMinor: [1000, 1100])
        )
    }

    func testConflictingUnlabelledCandidatesStayUnresolved() {
        let decision = ReceiptTotalSelector.select(
            composedRows: ["mystery $10.00", "unknown $11.00"],
            candidates: [candidate(1000, 1...1), candidate(1100, 2...2)]
        )

        XCTAssertNil(decision.selectedValueMinor)
        XCTAssertEqual(
            decision.reason,
            .conflictingCandidates(labelKind: nil, valuesMinor: [1000, 1100])
        )
    }

    func testEqualPositiveCandidatesAreAcceptedWithoutATieBreak() {
        let decision = ReceiptTotalSelector.select(
            composedRows: ["Total: $65.56", "AMOUNT: $65.56"],
            candidates: [candidate(6556, 1...1), candidate(6556, 2...2)]
        )

        XCTAssertEqual(decision.selectedValueMinor, 6556)
        XCTAssertEqual(decision.reason, .candidatesAgree)
    }

    private func candidate(_ valueMinor: Int, _ range: ClosedRange<Int>) -> ReceiptTotalSelector.Candidate {
        ReceiptTotalSelector.Candidate(valueMinor: valueMinor, ownedRowRange: range)
    }
}

/// 印刷的 `Total:` 行即便没被任何分片提名为候选，也该胜出。
///
/// 2026-09-08 真机实测的那一档。Great Wall 的票在满分辨率下 OCR 把
/// `Total: 81.85` 读得完全正确，但分片解析器只上报了自己加出来的 5316，
/// 8185 从来没进过候选，于是 App 报出 $53.16——票面上唯一正确的答案没有参选资格。
final class PrintedTotalCandidateTests: XCTestCase {
    private let footer = [
        "lax: 58.98",
        "Total: 81.85",
        "Paynent: $31.85",
        "Cash thalige: $a.88",
        "You Saved: $6.45",
    ]

    private func candidate(_ minor: Int) -> ReceiptTotalSelector.Candidate {
        .init(valueMinor: minor, ownedRowRange: 1...5)
    }

    func testPrintedTotalBeatsAnItemSumThatNobodyPrinted() {
        let decision = ReceiptTotalSelector.select(
            composedRows: footer,
            candidates: [candidate(5316)]
        )
        XCTAssertEqual(decision.selectedValueMinor, 8185, "票面印着 81.85，不该报 53.16")
    }

    /// 读坏的标签不给参选资格——猜标签比不猜更容易把错值扶上位。
    func testCorruptedTotalLabelDoesNotEarnACandidateSlot() {
        let corrupted = footer.map { $0.replacingOccurrences(of: "Total:", with: "lotal:") }
        let decision = ReceiptTotalSelector.select(
            composedRows: corrupted,
            candidates: [candidate(5316)]
        )
        XCTAssertEqual(decision.selectedValueMinor, 5316, "标签读坏时不该凭空提名 8185")
    }

    /// `You Saved:` 这类已经在 non-payable 表里的行，印的金额不能当总额。
    func testSavingsLineIsNotTreatedAsAPrintedTotal() {
        let decision = ReceiptTotalSelector.select(
            composedRows: ["You Saved: $6.45", "Subtotal: $81.85"],
            candidates: [candidate(5316)]
        )
        XCTAssertNotEqual(decision.selectedValueMinor, 645)
    }
}
