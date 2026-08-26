import XCTest
@testable import ReceiptSplitterCore

final class ParsedReceiptNormalizerTests: XCTestCase {
    /// Hawaii Supermarket 淡墨小票：热敏头把价格首位印虚，`JAPAN NOODLE 25.39 OZ`
    /// 那行的 6.99 整个没读到，模型退而把规格数字 25.39 当成了价格。这个假价格
    /// 必须被清零，交给校对页标红补全，而不是顶着一个"合理"数字混过去。
    func testSizeNumberMistakenForPriceIsRejected() {
        let parsed = ParsedReceipt(
            merchantName: "HAWAII SUPERMARKET",
            dateISO8601: "2026-07-18",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "KK SODIUM SOY SAUCE", quantity: 1, amountMinor: 399, sourceLine: "KK SODIUM SOY SAUCE 3.99 A"),
                ParsedReceiptItem(name: "JAPAN NOODLE", quantity: 1, amountMinor: 2539, sourceLine: "JAPAN NO0DLE 25.39 OZ"),
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1098,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed, ocrTextLines: [])

        XCTAssertEqual(normalized.items[1].amountMinor, 0, "规格数字冒充的价格应清零待补")
        XCTAssertEqual(normalized.items[0].amountMinor, 399, "同票其余正常项目不受影响")
    }

    /// 最重要的防回归约束：账已经对平的小票，无论金额长得多像规格数字都不许动。
    func testReconciledReceiptIsNeverTouchedBySizeNumberGuard() {
        let parsed = ParsedReceipt(
            merchantName: "SHOP",
            dateISO8601: "2026-07-18",
            currency: .usd,
            items: [ParsedReceiptItem(name: "MILK", quantity: 1, amountMinor: 100, sourceLine: "MILK 1 GAL")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 100,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed, ocrTextLines: [])

        XCTAssertEqual(normalized.items[0].amountMinor, 100, "账已平就绝不能改金额")
    }

    /// 没印总额时无从判断对错，同样不动手。
    func testGuardStandsDownWhenNoPrintedTotal() {
        let parsed = ParsedReceipt(
            merchantName: "SHOP",
            dateISO8601: "2026-07-18",
            currency: .usd,
            items: [ParsedReceiptItem(name: "CHIPS", quantity: 1, amountMinor: 1600, sourceLine: "CHIPS 16 OZ")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed, ocrTextLines: [])

        XCTAssertEqual(normalized.items[0].amountMinor, 1600, "没有总额可对照时不该猜")
    }

    func testCostcoInstantSavingsSummaryNotDoubleCountedInDiscount() {
        // Per-line instant savings already counted (15.60) AND the model also added
        // the "INSTANT SAVINGS 15.60" summary → discount doubled to 31.20.
        let parsed = ParsedReceipt(
            merchantName: "COSTCO",
            dateISO8601: "2026-06-27",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Groceries", quantity: 1, amountMinor: 27318, sourceLine: "")],
            taxMinor: 1265,
            tipMinor: 240,
            discountMinor: 3120,
            totalMinor: 27263,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(
            parsed,
            ocrTextLines: ["INSTANT SAVINGS 15.60"]
        )

        XCTAssertEqual(normalized.discountMinor, 1560, "INSTANT SAVINGS 汇总不应被重复计入优惠")
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [], "去重后应对平")
    }

    func testImplausiblyLargeTaxIsRecoveredAsTotalMinusSubtotal() {
        // Costco-style misread: the printed SUBTOTAL (259.98) landed in taxMinor.
        let parsed = ParsedReceipt(
            merchantName: "COSTCO",
            dateISO8601: "2026-06-27",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Groceries", quantity: 1, amountMinor: 25013, sourceLine: "")],
            taxMinor: 25998,
            tipMinor: 2916,
            discountMinor: 2560,
            totalMinor: 27263,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.taxMinor, 1265, "税费应从误读的小计恢复为 总额 - 小计 = 12.65")
    }

    func testPlausibleTaxIsLeftUnchanged() {
        let parsed = ParsedReceipt(
            merchantName: "Cafe",
            dateISO8601: "2026-06-27",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Lunch", quantity: 1, amountMinor: 10000, sourceLine: "")],
            taxMinor: 800,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 10800,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.taxMinor, 800, "正常税率不应被改动")
    }

    func testImplausibleTaxZeroedWhenNoPlausibleRecovery() {
        let parsed = ParsedReceipt(
            merchantName: "Shop",
            dateISO8601: "2026-06-27",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Thing", quantity: 1, amountMinor: 5000, sourceLine: "")],
            taxMinor: 15000,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 27263,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.taxMinor, 0, "无法安全恢复时把离谱税费清零")
    }

    func testAppliesCollegeStudentOffUnassignedLineWhenItResolvesTotalMismatch() {
        let parsed = ParsedReceipt(
            merchantName: "Campus Cafe",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Sandwich", quantity: 1, amountMinor: 1000, sourceLine: "Sandwich 10.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 800,
            unassignedAmountLines: ["COLLEGE STUDENT OFF -2.00"]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.discountMinor, 200)
        XCTAssertEqual(normalized.unassignedAmountLines, [])
        XCTAssertEqual(normalized.items.map(\.name), ["Sandwich"])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testMovesPositiveCollegeStudentOffItemToDiscountWhenItResolvesTotalMismatch() {
        let parsed = ParsedReceipt(
            merchantName: "Campus Cafe",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Sandwich", quantity: 1, amountMinor: 1000, sourceLine: "Sandwich 10.00"),
                ParsedReceiptItem(name: "College Student Off", quantity: 1, amountMinor: 200, sourceLine: "College Student Off 2.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 800,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.discountMinor, 200)
        XCTAssertEqual(normalized.items.map(\.name), ["Sandwich"])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testMovesNegativeCollegeStudentOffItemToDiscountWhenItResolvesNegativeItemIssue() {
        let parsed = ParsedReceipt(
            merchantName: "Campus Cafe",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Sandwich", quantity: 1, amountMinor: 1000, sourceLine: "Sandwich 10.00"),
                ParsedReceiptItem(name: "College Student Off", quantity: 1, amountMinor: -200, sourceLine: "College Student Off -2.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 800,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.discountMinor, 200)
        XCTAssertEqual(normalized.items.map(\.name), ["Sandwich"])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testLeavesDiscountCandidateAloneWhenApplyingItWouldNotMatchTotal() {
        let parsed = ParsedReceipt(
            merchantName: "Campus Cafe",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Sandwich", quantity: 1, amountMinor: 1000, sourceLine: "Sandwich 10.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 900,
            unassignedAmountLines: ["COLLEGE STUDENT OFF -2.00"]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized, parsed)
    }

    func testDoesNotApplyInformationalSavingsTotalAsDiscount() {
        let parsed = ParsedReceipt(
            merchantName: "Market",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Groceries", quantity: 1, amountMinor: 1000, sourceLine: "Groceries 10.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 800,
            unassignedAmountLines: ["SAVINGS TOTAL 2.00"]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized, parsed)
    }

    func testRemovesInformationalYouSavedFromExistingDiscountWhenItResolvesMismatch() {
        let parsed = ParsedReceipt(
            merchantName: "99 Ranch Market #208",
            dateISO8601: "2026-05-05",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "思念猪肉芹菜水饺", quantity: 1, amountMinor: 369, sourceLine: "SYNEAR DUMPLING PORK CELERY $3.69 F"),
                ParsedReceiptItem(name: "伊利巧乐兹", quantity: 1, amountMinor: 549, sourceLine: "YILI QIAOLEZI CLASSIC BLUBRRY $5.49 F"),
                ParsedReceiptItem(name: "带骨猪里脊", quantity: 1, amountMinor: 1606, sourceLine: "NATURAL PORK LOIN ROAST-BON $16.06 F"),
                ParsedReceiptItem(name: "牛腱子", quantity: 1, amountMinor: 3947, sourceLine: "BEEF BANANA SHANK $39.47 F")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 674,
            totalMinor: 6147,
            unassignedAmountLines: [
                "You Saved: $3.50",
                "COLLEGE STUDENT 5% OFF: -$3.24"
            ]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.discountMinor, 324)
        XCTAssertEqual(normalized.unassignedAmountLines, [])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testRemovesAmazonFreeShippingDiscountWhenShippingWasAlreadyOffset() {
        let parsed = ParsedReceipt(
            merchantName: "Amazon",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Optimum Nutrition Gold Standard", quantity: 1, amountMinor: 9635, sourceLine: "Optimum Nutrition Gold Standard $96.35"),
                ParsedReceiptItem(name: "VELOMIX Protein", quantity: 1, amountMinor: 999, sourceLine: "VELOMIX Protein $9.99")
            ],
            taxMinor: 1036,
            tipMinor: 0,
            discountMinor: 299,
            totalMinor: 11670,
            unassignedAmountLines: [
                "Shipping & Handling: $2.99",
                "Free Shipping: -$2.99"
            ]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.discountMinor, 0)
        XCTAssertEqual(normalized.tipMinor, 0)
        XCTAssertEqual(normalized.unassignedAmountLines, [])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testAppliesUnassignedDeliveryFeeAsFeeWhenItResolvesTotalMismatch() {
        let parsed = ParsedReceipt(
            merchantName: "Delivery Store",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Protein", quantity: 1, amountMinor: 10000, sourceLine: "Protein $100.00")
            ],
            taxMinor: 1000,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 11299,
            unassignedAmountLines: ["Shipping & Handling: $2.99"]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.discountMinor, 0)
        XCTAssertEqual(normalized.tipMinor, 299)
        XCTAssertEqual(normalized.unassignedAmountLines, [])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testPreservesRealDiscountWhenUnassignedShippingFeeBalancesIt() {
        let parsed = ParsedReceipt(
            merchantName: "Delivery Store",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Protein", quantity: 1, amountMinor: 10000, sourceLine: "Protein $100.00")
            ],
            taxMinor: 1000,
            tipMinor: 0,
            discountMinor: 299,
            totalMinor: 11000,
            unassignedAmountLines: ["Shipping & Handling: $2.99"]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.discountMinor, 299)
        XCTAssertEqual(normalized.tipMinor, 299)
        XCTAssertEqual(normalized.unassignedAmountLines, [])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testAppliesUnassignedCRVDepositLinesAsFeesWhenItResolvesTotalMismatch() {
        let parsed = ParsedReceipt(
            merchantName: "Costco Wholesale",
            dateISO8601: "2026-04-18",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "KS 水 加仑", quantity: 1, amountMinor: 549, sourceLine: "931484 KS WATER GAL 5.49"),
                ParsedReceiptItem(name: "KS 绿茶", quantity: 1, amountMinor: 1079, sourceLine: "521456 KS D-GRN TEA 10.79")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1863,
            unassignedAmountLines: [
                "9900000000 CA REDEMP VA 0.60",
                "6600000000 CA REDEMP VA 1.75"
            ]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.tipMinor, 235)
        XCTAssertEqual(normalized.discountMinor, 0)
        XCTAssertEqual(normalized.unassignedAmountLines, [])
        XCTAssertEqual(normalized.items.count, 2)
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testInjectsDroppedCRVDepositLinesFromOCRTextWhenItResolvesTotalMismatch() {
        let parsed = ParsedReceipt(
            merchantName: "Costco Wholesale",
            dateISO8601: "2026-04-18",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "KS 水 加仑", quantity: 1, amountMinor: 549, sourceLine: "931484 KS WATER GAL 5.49"),
                ParsedReceiptItem(name: "KS 水 加仑", quantity: 1, amountMinor: 549, sourceLine: "931484 KS WATER GAL 5.49")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1218,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed, ocrTextLines: [
            "931484 KS WATER GAL 5.49",
            "E 9900000000 CA REDEMP VA 0.60",
            "931484 KS WATER GAL 5.49",
            "E 9900000000 CA REDEMP VA  0.60",
            "SUBTOTAL 12.18",
            "**** TOTAL 12.18"
        ])

        // 押金折进各自那瓶水（不再进费用桶），第 N 行押金配第 N 瓶。
        XCTAssertEqual(normalized.tipMinor, 0, "丢掉的 CRV 押金应折进对应饮料，而不是费用")
        XCTAssertEqual(normalized.items.map(\.amountMinor), [609, 609])
        XCTAssertEqual(normalized.items.map(\.crvMinor), [60, 60])
        XCTAssertEqual(normalized.unassignedAmountLines, [])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testMovesTrailingMinusInstantSavingsItemToDiscountAndRecoversDroppedDeposits() {
        let parsed = ParsedReceipt(
            merchantName: "Costco Wholesale",
            dateISO8601: "2026-04-18",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "牛肩肉排", quantity: 1, amountMinor: 3922, sourceLine: "34182 CHUCK STEAK 39.22"),
                ParsedReceiptItem(name: "牛肉折扣", quantity: 1, amountMinor: 800, sourceLine: "0000378935 / BEEF CHUCK 8.00-"),
                ParsedReceiptItem(name: "KS 水 加仑", quantity: 1, amountMinor: 549, sourceLine: "931484 KS WATER GAL 5.49")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 4046,
            unassignedAmountLines: []
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed, ocrTextLines: [
            "34182 CHUCK STEAK 39.22",
            "0000378935 / BEEF CHUCK 8.00-",
            "931484 KS WATER GAL 5.49",
            "6600000000 CA REDEMP VA 1.75",
            "6900000000 CA REDEMP VA 2.00",
            "SUBTOTAL 40.46",
            "**** TOTAL 40.46"
        ])

        XCTAssertEqual(normalized.discountMinor, 800, "尾随减号的即时折扣行应从项目移到优惠")
        // 折扣归位后，第二次折叠把捞回的押金从费用桶转到水上。
        XCTAssertEqual(normalized.tipMinor, 0, "捞回的 CRV 押金应折进水，而不是留在费用")
        XCTAssertEqual(normalized.items.map(\.name), ["牛肩肉排", "KS 水 加仑"])
        XCTAssertEqual(normalized.items.map(\.amountMinor), [3922, 924])
        XCTAssertEqual(normalized.items.map(\.crvMinor), [0, 375])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }

    func testAppliesTrailingMinusUnassignedLineAsDiscount() {
        let parsed = ParsedReceipt(
            merchantName: "Costco Wholesale",
            dateISO8601: "2026-04-18",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "牛肩肉排", quantity: 1, amountMinor: 3922, sourceLine: "34182 CHUCK STEAK 39.22"),
                ParsedReceiptItem(name: "KS 水 加仑", quantity: 1, amountMinor: 549, sourceLine: "931484 KS WATER GAL 5.49")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 3671,
            unassignedAmountLines: ["0000378935 / BEEF CHUCK 8.00-"]
        )

        let normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(parsed)

        XCTAssertEqual(normalized.discountMinor, 800)
        XCTAssertEqual(normalized.unassignedAmountLines, [])
        XCTAssertEqual(ParsedReceiptValidator.validate(normalized), [])
    }
}
