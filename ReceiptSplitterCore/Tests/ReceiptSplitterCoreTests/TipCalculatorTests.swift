import XCTest
@testable import ReceiptSplitterCore

final class TipCalculatorTests: XCTestCase {
    func testPreTaxBaseExcludesTaxAndSubtractsDiscount() {
        let baseMinor = TipCalculator.baseMinor(
            itemTotalMinor: 9_000,
            taxMinor: 810,
            discountMinor: 360,
            base: .preTax
        )
        XCTAssertEqual(baseMinor, 8_640)
    }

    func testPostTaxBaseAddsTax() {
        let baseMinor = TipCalculator.baseMinor(
            itemTotalMinor: 9_000,
            taxMinor: 810,
            discountMinor: 360,
            base: .postTax
        )
        XCTAssertEqual(baseMinor, 9_450)
    }

    func testBaseNeverGoesNegative() {
        let baseMinor = TipCalculator.baseMinor(
            itemTotalMinor: 500,
            taxMinor: 0,
            discountMinor: 900,
            base: .preTax
        )
        XCTAssertEqual(baseMinor, 0)
    }

    func testTipRoundsToNearestCent() {
        // 86.40 × 20% = 17.28 exactly
        XCTAssertEqual(TipCalculator.tipMinor(baseMinor: 8_640, basisPoints: 2_000), 1_728)
        // 33.33 × 18% = 5.9994 → 6.00
        XCTAssertEqual(TipCalculator.tipMinor(baseMinor: 3_333, basisPoints: 1_800), 600)
        // 10.01 × 15% = 1.5015 → 1.50
        XCTAssertEqual(TipCalculator.tipMinor(baseMinor: 1_001, basisPoints: 1_500), 150)
    }

    func testTipIsZeroForEmptyBaseOrPercent() {
        XCTAssertEqual(TipCalculator.tipMinor(baseMinor: 0, basisPoints: 2_000), 0)
        XCTAssertEqual(TipCalculator.tipMinor(baseMinor: 8_640, basisPoints: 0), 0)
    }

    /// 手填 $20 切回按比例时反推的百分比，换算回去要落在同一分上。
    func testImpliedBasisPointsRoundTripsToTheSameCent() {
        let baseMinor = 8_400
        let basisPoints = TipCalculator.impliedBasisPoints(tipMinor: 2_000, baseMinor: baseMinor)
        XCTAssertEqual(basisPoints, 2_381)
        XCTAssertEqual(TipCalculator.tipMinor(baseMinor: baseMinor, basisPoints: 2_381), 2_000)
    }

    func testImpliedBasisPointsNeedsARealBase() {
        XCTAssertNil(TipCalculator.impliedBasisPoints(tipMinor: 2_000, baseMinor: 0))
        XCTAssertNil(TipCalculator.impliedBasisPoints(tipMinor: 0, baseMinor: 8_400))
        XCTAssertNil(TipCalculator.impliedBasisPoints(tipMinor: 2_000, baseMinor: -100))
    }

    /// 扫描票走完 normalizer 之后税被摊进了单价、票级 taxMinor 归零。这时"税前
    /// 小计"必须把那部分税剥回去，否则按税后金额算小费，而且税前/税后开关失效。
    func testTipBaseExcludesTaxAlreadyFoldedIntoItemPrices() {
        let receipt = ParsedReceipt(
            merchantName: "Diner",
            dateISO8601: "2026-07-24",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Pasta", quantity: 1, amountMinor: 4_380, sourceLine: "PASTA", isTaxable: true, taxMinor: 380),
                ParsedReceiptItem(name: "Steak", quantity: 1, amountMinor: 4_818, sourceLine: "STEAK", isTaxable: true, taxMinor: 418)
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 9_198,
            unassignedAmountLines: []
        )

        XCTAssertEqual(receipt.itemTotalMinor, 9_198)
        XCTAssertEqual(receipt.effectiveTaxMinor, 798)
        XCTAssertEqual(receipt.tipBaseMinor(for: .preTax), 8_400, "税前小计要剥掉已折进单价的税")
        XCTAssertEqual(receipt.tipBaseMinor(for: .postTax), 9_198)
        XCTAssertEqual(TipCalculator.tipMinor(baseMinor: receipt.tipBaseMinor(for: .preTax), basisPoints: 2_000), 1_680)
    }

    /// 税还留在票级桶里的票（没走成按项分摊）算法不变。
    func testTipBaseStillWorksWhenTaxStaysAtReceiptLevel() {
        let receipt = ParsedReceipt(
            merchantName: "Diner",
            dateISO8601: "2026-07-24",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Combo", quantity: 1, amountMinor: 8_400, sourceLine: "COMBO")],
            taxMinor: 798,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 9_198,
            unassignedAmountLines: []
        )
        XCTAssertEqual(receipt.tipBaseMinor(for: .preTax), 8_400)
        XCTAssertEqual(receipt.tipBaseMinor(for: .postTax), 9_198)
    }

    /// 极端输入不能把 App 打崩：比例和金额都要夹住，加法要饱和不要陷阱。
    func testExtremeInputsSaturateInsteadOfTrapping() {
        XCTAssertEqual(TipCalculator.clampedBasisPoints(Int.max), TipCalculator.maxBasisPoints)
        XCTAssertEqual(TipCalculator.clampedTipMinor(Int.max), TipCalculator.maxTipMinor)
        XCTAssertEqual(TipCalculator.tipMinor(baseMinor: Int.max, basisPoints: Int.max), TipCalculator.maxTipMinor)

        let receipt = ParsedReceipt(
            merchantName: "Diner",
            dateISO8601: "2026-07-24",
            currency: .usd,
            items: [ParsedReceiptItem(name: "X", quantity: 1, amountMinor: 100, sourceLine: "X")],
            taxMinor: 0,
            tipMinor: Int.max,
            discountMinor: 0,
            totalMinor: Int.max,
            unassignedAmountLines: [],
            customTip: CustomTip(amountMinor: 1_000)
        )
        XCTAssertEqual(receipt.payableTipMinor, .max)
        XCTAssertEqual(receipt.payableTotalMinor, .max)
    }

    func testAmountPresetsFollowCurrency() {
        XCTAssertEqual(TipCalculator.presetAmountsMinor(for: .usd), [500, 1_000, 1_500, 2_000])
        XCTAssertEqual(TipCalculator.presetAmountsMinor(for: .rmb), [1_000, 2_000, 5_000, 10_000])
    }

    func testPercentTextTrimsTrailingZeros() {
        XCTAssertEqual(TipCalculator.percentText(basisPoints: 2_000), "20%")
        XCTAssertEqual(TipCalculator.percentText(basisPoints: 1_750), "17.5%")
        XCTAssertEqual(TipCalculator.percentText(basisPoints: 1_805), "18.05%")
        XCTAssertNil(TipCalculator.percentText(basisPoints: nil))
    }

    func testCustomTipLabelShowsPercentWhenKnown() {
        XCTAssertEqual(CustomTip(amountMinor: 1_728, basisPoints: 2_000).displayLabel, "小费 20%")
        XCTAssertEqual(CustomTip(amountMinor: 1_500).displayLabel, "小费")
    }

    /// 补录的小费不参与票面对账：加了小费之后校验依然通过，否则"继续分账"会被禁用。
    func testCustomTipDoesNotBreakPrintedTotalReconciliation() {
        let receipt = ParsedReceipt(
            merchantName: "Diner",
            dateISO8601: "2026-07-24",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Steak", quantity: 1, amountMinor: 9_000, sourceLine: "STEAK 90.00")],
            taxMinor: 810,
            tipMinor: 0,
            discountMinor: 360,
            totalMinor: 9_450,
            unassignedAmountLines: [],
            customTip: CustomTip(amountMinor: 1_728, basisPoints: 2_000)
        )

        XCTAssertTrue(ParsedReceiptValidator.validate(receipt).isEmpty)
        XCTAssertEqual(receipt.payableTipMinor, 1_728)
        XCTAssertEqual(receipt.payableTotalMinor, 11_178)
        XCTAssertEqual(receipt.tipBaseMinor(for: .preTax), 8_640)
    }

    func testNegativeCustomTipIsFlagged() {
        let receipt = ParsedReceipt(
            merchantName: "Diner",
            dateISO8601: "2026-07-24",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Steak", quantity: 1, amountMinor: 1_000, sourceLine: "STEAK 10.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1_000,
            unassignedAmountLines: [],
            customTip: CustomTip(amountMinor: -100)
        )
        XCTAssertTrue(ParsedReceiptValidator.validate(receipt).contains(.negativeAmount(field: "customTipMinor")))
    }

    /// 老快照里没有 customTip 字段，必须照样解码。
    func testReceiptWithoutCustomTipStillDecodes() throws {
        let json = """
        {"id":"F0E1D2C3-B4A5-4968-8778-695A4B3C2D1E","merchantName":"Diner","date":774000000,
         "currency":"USD","payerPersonId":"F0E1D2C3-B4A5-4968-8778-695A4B3C2D1F","source":"photo",
         "rawTotalMinor":1000,"taxMinor":0,"tipMinor":0,"discountMinor":0,
         "createdAt":774000000,"updatedAt":774000000}
        """
        let receipt = try JSONDecoder().decode(Receipt.self, from: Data(json.utf8))
        XCTAssertNil(receipt.customTip)
        XCTAssertEqual(receipt.printedTipMinor, 0)
    }

    /// 项目金额全是 0（淡墨票 OCR 全没读出来）时也别把小费吞掉：没有消费比例
    /// 可依，就在参与人之间均摊，余数照旧给付款人。
    func testTipIsSplitEvenlyWhenNobodyHasPositiveConsumption() {
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#000000", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#111111", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let receiptId = UUID()
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "读不出来的项目", quantity: 1, amountMinor: 0, sourceLineReference: nil)
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Diner",
            date: Date(timeIntervalSince1970: 0),
            currency: .usd,
            payerPersonId: alice.id,
            source: .photo,
            rawTotalMinor: 2_001,
            taxMinor: 0,
            tipMinor: 2_001,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0),
            customTip: CustomTip(amountMinor: 2_001)
        )

        let responsibilities = LedgerCalculator.responsibilities(
            for: receipt,
            receiptItems: [item],
            itemShares: [
                ItemShare(id: UUID(), receiptItemId: item.id, personId: alice.id, amountMinor: 0, isManualOverride: false),
                ItemShare(id: UUID(), receiptItemId: item.id, personId: bob.id, amountMinor: 0, isManualOverride: false)
            ],
            people: [alice, bob]
        )

        XCTAssertEqual(responsibilities[bob.id], 1_000)
        XCTAssertEqual(responsibilities[alice.id], 1_001, "余数给付款人")
        XCTAssertEqual((responsibilities[alice.id] ?? 0) + (responsibilities[bob.id] ?? 0), 2_001, "一分钱都不能丢")
    }

    /// 分摊时补录的小费已经并进 tipMinor，和税费一样按各人消费比例走。
    func testCustomTipIsSplitProportionally() {
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#000000", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#111111", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let receiptId = UUID()
        let steak = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Steak", quantity: 1, amountMinor: 6_000, sourceLineReference: nil)
        let salad = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Salad", quantity: 1, amountMinor: 3_000, sourceLineReference: nil)
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Diner",
            date: Date(timeIntervalSince1970: 0),
            currency: .usd,
            payerPersonId: alice.id,
            source: .photo,
            rawTotalMinor: 10_800,
            taxMinor: 0,
            tipMinor: 1_800,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0),
            customTip: CustomTip(amountMinor: 1_800, basisPoints: 2_000)
        )

        let responsibilities = LedgerCalculator.responsibilities(
            for: receipt,
            receiptItems: [steak, salad],
            itemShares: [
                ItemShare(id: UUID(), receiptItemId: steak.id, personId: bob.id, amountMinor: 6_000, isManualOverride: false),
                ItemShare(id: UUID(), receiptItemId: salad.id, personId: alice.id, amountMinor: 3_000, isManualOverride: false)
            ],
            people: [alice, bob]
        )

        // 20% 小费按 60/30 的消费比例摊：Bob $12.00、Alice $6.00
        XCTAssertEqual(responsibilities[bob.id], 7_200)
        XCTAssertEqual(responsibilities[alice.id], 3_600)
    }
}
