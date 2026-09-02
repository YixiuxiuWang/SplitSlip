import XCTest
@testable import ReceiptSplitterCore

/// CRV 押金折叠为什么在那张 Costco 票上没生效——以及它在健康票上是好的。
final class CRVFoldingBoundaryTests: XCTestCase {

    private func receipt(items: [ParsedReceiptItem], tipMinor: Int, totalMinor: Int) -> ParsedReceipt {
        ParsedReceipt(merchantName: "COSTCO", dateISO8601: "2026-08-22", currency: .usd,
                      items: items, taxMinor: 0, tipMinor: tipMinor, discountMinor: 0,
                      totalMinor: totalMinor, unassignedAmountLines: [])
    }

    private let healthyRows = [
        "931484 KS WATER GAL 5.49",
        "E 9900000000 CA REDEMP VA 0.60",
        "931484 KS WATER GAL 5.49",
        "E 9900000000 CA REDEMP VA 0.60",
        "SUBTOTAL 12.18",
        "TAX 0.00",
        "**** TOTAL 12.18"
    ]

    /// 票读对时，两笔押金各自折进上面那瓶水：金额加上去，`crvMinor` 记下出处。
    func testCRVFoldsOnAHealthyReceipt() {
        let items = [
            ParsedReceiptItem(name: "KS WATER GAL", quantity: 1, amountMinor: 549,
                              sourceLine: "931484 KS WATER GAL 5.49"),
            ParsedReceiptItem(name: "KS WATER GAL", quantity: 1, amountMinor: 549,
                              sourceLine: "931484 KS WATER GAL 5.49")
        ]
        let out = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(
            receipt(items: items, tipMinor: 0, totalMinor: 1218), ocrTextLines: healthyRows)

        XCTAssertEqual(out.items.map(\.amountMinor), [609, 609], "5.49 + 0.60 押金")
        XCTAssertEqual(out.items.map(\.crvMinor), [60, 60])
    }

    /// 押金被模型误记成小费时，折叠会同时把 tip 清零——这条分支**依赖 tip 还在**。
    func testCRVMisfiledAsTipIsRecovered() {
        let items = [
            ParsedReceiptItem(name: "KS WATER GAL", quantity: 1, amountMinor: 549,
                              sourceLine: "931484 KS WATER GAL 5.49"),
            ParsedReceiptItem(name: "KS WATER GAL", quantity: 1, amountMinor: 549,
                              sourceLine: "931484 KS WATER GAL 5.49")
        ]
        let out = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(
            receipt(items: items, tipMinor: 120, totalMinor: 1218), ocrTextLines: healthyRows)

        XCTAssertEqual(out.tipMinor, 0, "押金从小费桶里被拿回来了")
        XCTAssertEqual(out.items.map(\.crvMinor), [60, 60])
    }

    /// **两种顺序结果相同**——折叠对管线顺序不敏感，这是好事，记下来免得以后瞎担心。
    ///
    /// 一开始我以为「先清小费」会破坏折叠：那条分支的判据是
    /// 「小费恰好等于押金之和」，小费没了判据就不成立。写出来才发现推错了——
    /// 当 `tip == foldSum` 时，`items + tip == total` 和 `items + foldSum == total`
    /// 是同一个等式，所以清掉小费只是从「误记成小费」那条分支
    /// 落到「押金被整条丢掉」那条，照样折。
    func testCRVFoldingIsRobustToTipRejectionOrder() {
        let items = [
            ParsedReceiptItem(name: "KS WATER GAL", quantity: 1, amountMinor: 549,
                              sourceLine: "931484 KS WATER GAL 5.49"),
            ParsedReceiptItem(name: "KS WATER GAL", quantity: 1, amountMinor: 549,
                              sourceLine: "931484 KS WATER GAL 5.49")
        ]
        let input = receipt(items: items, tipMinor: 120, totalMinor: 1218)

        // 顺序 A：先清小费，再折叠
        let tipFirst = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(
            PhantomTipRejector.rejectingPhantomTip(input, ocrTextLines: healthyRows),
            ocrTextLines: healthyRows)

        // 顺序 B：先折叠，再清小费（管线里就是这么排的）
        let foldFirst = PhantomTipRejector.rejectingPhantomTip(
            ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(input, ocrTextLines: healthyRows),
            ocrTextLines: healthyRows)

        XCTAssertEqual(tipFirst.items.map(\.crvMinor), [60, 60])
        XCTAssertEqual(foldFirst.items.map(\.crvMinor), [60, 60])
        XCTAssertEqual(tipFirst.tipMinor, 0)
        XCTAssertEqual(foldFirst.tipMinor, 0)
    }

    /// 串行让其他商品丢了价格时，这张 Costco 票仍然应恢复票面明印的
    /// 两笔押金。折完继续对不上没关系：这会保留 totalMismatch，不会用 CRV
    /// 去隐藏无关的丢价错误。
    func testCRVFoldingUsesPrintedEvidenceWhenTotalIsAlreadyBroken() {
        let items = [
            ParsedReceiptItem(name: "KS WATER GAL", quantity: 1, amountMinor: 549,
                              sourceLine: "931484 KS WATER GAL 5.49"),
            ParsedReceiptItem(name: "KS WATER GAL", quantity: 1, amountMinor: 0,
                              sourceLine: "931484 KS WATER GAL")
        ]
        let brokenRows = ["931484 KS WATER GAL 5.49", "E CA REDEMP VA 0.60",
                          "931484 KS WATER GAL", "E REDEMP VA 0.60", "SUBTOTAL 133.86"]
        let out = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(
            receipt(items: items, tipMinor: 240, totalMinor: 13386), ocrTextLines: brokenRows)

        XCTAssertEqual(out.items.map(\.amountMinor), [609, 60])
        XCTAssertEqual(out.items.map(\.crvMinor), [60, 60],
                       "两行都有押金关键字、金额和上方精确匹配的商品行")
        XCTAssertNotEqual(out.items.reduce(0) { $0 + $1.amountMinor } + out.tipMinor,
                          out.totalMinor,
                          "恢复 CRV 不应伪装已经对平")
    }
}
