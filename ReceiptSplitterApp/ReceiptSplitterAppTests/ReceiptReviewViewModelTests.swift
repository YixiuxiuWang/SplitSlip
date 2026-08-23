import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class ReceiptReviewViewModelTests: XCTestCase {
    func testShowsMismatchDifference() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 600,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "总额差 $1.00")
        XCTAssertEqual(vm.validationDetailMessage, "项目 $5.00 - 优惠 $0.00 + 税费 $0.00 + 小费/费用 $0.00 = $5.00，总额 $6.00")
        XCTAssertFalse(vm.isValid)
    }

    func testFlagsZeroAmountItemAndHintsWhenTotalMismatch() {
        // Hawaii 情形：甜辣酱价被 OCR 漏识=0.00，导致对不上。该项应被标记，提示
        // 指向高亮项；修对后标记与提示都消失。
        let parsed = ParsedReceipt(
            merchantName: "HAWAII SUPERMARKET",
            dateISO8601: "2026-06-27",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Cilantro", quantity: 1, amountMinor: 49, sourceLine: "CILANTRO 0.49"),
                ParsedReceiptItem(name: "Sweet Chili", quantity: 1, amountMinor: 0, sourceLine: "SWT CHIL SCE 5.64 OZ")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 228,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertTrue(vm.hasTotalMismatch)
        XCTAssertFalse(vm.isItemAmountSuspect(at: 0))
        XCTAssertTrue(vm.isItemAmountSuspect(at: 1))
        XCTAssertEqual(vm.reconciliationHint?.contains("高亮项"), true)

        vm.updateItemAmount(at: 1, text: "1.79")
        XCTAssertFalse(vm.hasTotalMismatch)
        XCTAssertFalse(vm.isItemAmountSuspect(at: 1))
        XCTAssertNil(vm.reconciliationHint)
    }

    func testDoesNotFlagZeroAmountItemWhenReconciled() {
        // 平账时金额为 0 的项（如赠品）不应被打扰。
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00"),
                ParsedReceiptItem(name: "Free sample", quantity: 1, amountMinor: 0, sourceLine: "FREE 0.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 500,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertFalse(vm.hasTotalMismatch)
        XCTAssertFalse(vm.isItemAmountSuspect(at: 1))
        XCTAssertNil(vm.reconciliationHint)
    }

    func testConvertUnassignedLineToItemExtractsAmountAndRemovesLine() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 500,
            unassignedAmountLines: ["BAG FEE 0.25", "MEMBER CARD"]
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.convertUnassignedLineToItem(at: 0)

        XCTAssertEqual(vm.parsedReceipt.unassignedAmountLines, ["MEMBER CARD"])
        XCTAssertEqual(vm.parsedReceipt.items.count, 2)
        XCTAssertEqual(vm.parsedReceipt.items.last?.name, "BAG FEE")
        XCTAssertEqual(vm.parsedReceipt.items.last?.amountMinor, 25)
        XCTAssertEqual(vm.parsedReceipt.items.last?.sourceLine, "BAG FEE 0.25")
    }

    func testConvertUnassignedLineWithoutAmountKeepsLineAsNameWithZeroAmount() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: ["MEMBER CARD"]
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.convertUnassignedLineToItem(at: 0)

        XCTAssertTrue(vm.parsedReceipt.unassignedAmountLines.isEmpty)
        XCTAssertEqual(vm.parsedReceipt.items.first?.name, "MEMBER CARD")
        XCTAssertEqual(vm.parsedReceipt.items.first?.amountMinor, 0)
    }

    func testIgnoreUnassignedLineRemovesOnlyThatLine() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: ["LINE A 1.00", "LINE B 2.00"]
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.ignoreUnassignedLine(at: 0)

        XCTAssertEqual(vm.parsedReceipt.unassignedAmountLines, ["LINE B 2.00"])
        XCTAssertTrue(vm.parsedReceipt.items.isEmpty)
    }

    func testValidReceiptHasNoValidationMessage() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 500,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertNil(vm.validationMessage)
        XCTAssertTrue(vm.isValid)
    }

    func testShowsMismatchEvenWhenAnotherIssueComesFirst() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 100,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "总额差 $1.00")
        XCTAssertFalse(vm.isValid)
    }

    func testInvalidReceiptWithoutMismatchIsNotValid() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertNil(vm.validationMessage)
        XCTAssertFalse(vm.isValid)
    }

    func testShowsNegativeAmountValidationMessage() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Refund", quantity: 1, amountMinor: -500, sourceLine: "Refund -5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: -500,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "金额不能为负数：总额")
        XCTAssertFalse(vm.isValid)
    }

    func testShowsNegativeItemAmountValidationMessageWithItemName() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Refund", quantity: 1, amountMinor: -500, sourceLine: "Refund -5.00")],
            taxMinor: 500,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "金额不能为负数：Refund")
        XCTAssertFalse(vm.isValid)
    }

    func testShowsNonPositiveQuantityValidationMessage() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 0, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 500,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        XCTAssertEqual(vm.validationMessage, "项目数量需要大于 0：Milk")
        XCTAssertFalse(vm.isValid)
    }

    func testUpdatingItemAmountTextUpdatesParsedReceiptAndValidation() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 600,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.updateItemAmount(at: 0, text: "$6.00")

        XCTAssertEqual(vm.parsedReceipt.items[0].amountMinor, 600)
        XCTAssertNil(vm.validationMessage)
        XCTAssertTrue(vm.isValid)
    }

    func testUpdatingSummaryAmountTextsSupportsTaxTipDiscountAndTotal() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 1000, sourceLine: "Milk 10.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1000,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.updateTaxAmount(text: "0.80")
        vm.updateTipAmount(text: "1.20")
        vm.updateDiscountAmount(text: "3")
        vm.updateTotalAmount(text: "9.00")

        XCTAssertEqual(vm.parsedReceipt.taxMinor, 80)
        XCTAssertEqual(vm.parsedReceipt.tipMinor, 120)
        XCTAssertEqual(vm.parsedReceipt.discountMinor, 300)
        XCTAssertEqual(vm.parsedReceipt.totalMinor, 900)
        XCTAssertTrue(vm.isValid)
    }

    func testSummaryFieldsDisplayDiscountFirstAndTotalLast() {
        XCTAssertEqual(
            ReceiptReviewViewModel.summaryFieldsInDisplayOrder,
            [.discount, .tax, .tip, .total]
        )
        XCTAssertEqual(ReceiptReviewViewModel.summaryFieldsInDisplayOrder.last, .total)
    }

    func testItemIconsAreVisualOnlyAndDerivedFromItemText() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Latte", quantity: 1, amountMinor: 500, sourceLine: "Latte 5.00"),
                ParsedReceiptItem(name: "Chicken Sandwich", quantity: 1, amountMinor: 900, sourceLine: "Chicken Sandwich 9.00"),
                ParsedReceiptItem(name: "牛奶", quantity: 1, amountMinor: 350, sourceLine: "牛奶 3.50"),
                ParsedReceiptItem(name: "Mystery Item", quantity: 1, amountMinor: 100, sourceLine: "Mystery Item 1.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1850,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        XCTAssertEqual(vm.itemIcon(at: 0), "☕️")
        XCTAssertEqual(vm.itemIcon(at: 1), "🥪")
        XCTAssertEqual(vm.itemIcon(at: 2), "🥛")
        XCTAssertEqual(vm.itemIcon(at: 3), "🛒")
        XCTAssertEqual(vm.parsedReceipt.items.map(\.name), ["Latte", "Chicken Sandwich", "牛奶", "Mystery Item"])
    }

    func testItemIconUsesWordBoundaryAndSpecificKeywordsFirst() {
        XCTAssertEqual(ItemIconProvider.icon(for: "牛肩肉排 34182 CHUCK STEAK 39.22"), "🥩", "STEAK 不能子串命中 tea")
        XCTAssertEqual(ItemIconProvider.icon(for: "有机散养鸡蛋 1068083 ORG FR EGGS"), "🥚", "鸡蛋应命中蛋而不是鸡")
        XCTAssertEqual(ItemIconProvider.icon(for: "KS 绿茶 521456 KS D-GRN TEA"), "🍵")
        XCTAssertEqual(ItemIconProvider.icon(for: "KS 椰子水 1394201 KS COCO WATE"), "🥥", "椰子水先于水")
        XCTAssertEqual(ItemIconProvider.icon(for: "KS 水 加仑 931484 KS WATER GAL"), "💧")
        XCTAssertEqual(ItemIconProvider.icon(for: "蓝莓 57554 BLUEBERRIES"), "🫐")
        XCTAssertEqual(ItemIconProvider.icon(for: "有机香蕉 2619 ORG BANANAS"), "🍌")
        XCTAssertEqual(ItemIconProvider.icon(for: "花椰菜 31255 CAULIFLOWER"), "🥦")
        XCTAssertEqual(ItemIconProvider.icon(for: "红葱头 126718 SHALLOTS"), "🧅")
        XCTAssertEqual(ItemIconProvider.icon(for: "有机法国豆 939542 ORGFRNCHBEAN"), "🫛")
        XCTAssertEqual(ItemIconProvider.icon(for: "蛋糕 CHEESECAKE"), "🍰", "蛋糕先于蛋")
        XCTAssertEqual(ItemIconProvider.icon(for: "水饺 SYNEAR DUMPLING"), "🥟", "水饺先于水")
        XCTAssertEqual(ItemIconProvider.icon(for: "Mystery Item"), "🛒")
    }

    func testItemIconFallsBackToCachedModelEmojiWhenKeywordsMiss() {
        let originalLookup = ItemIconProvider.cachedIconLookup
        defer { ItemIconProvider.cachedIconLookup = originalLookup }
        ItemIconProvider.cachedIconLookup = { normalizedName in
            normalizedName == "ahcc 免疫胶囊" ? "💊" : nil
        }

        XCTAssertEqual(ItemIconProvider.icon(forName: "AHCC 免疫胶囊", sourceLine: "1234567 AHCC 60CT"), "💊", "词表落空时用模型缓存的 emoji")
        XCTAssertEqual(ItemIconProvider.icon(forName: "完全未知商品", sourceLine: nil), "🛒", "两级都落空回退购物车")
        XCTAssertEqual(ItemIconProvider.icon(forName: "蓝莓", sourceLine: nil), "🫐", "词表优先于模型缓存")
    }

    func testInitializerKeepsItemNamesAndOriginalSourceLine() {
        let parsed = ParsedReceipt(
            merchantName: "99 Ranch",
            dateISO8601: "2026-05-05",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "思念猪肉芹菜水饺", quantity: 1, amountMinor: 369, sourceLine: "SYNEAR DUMPLING PORK CELERY $3.69 F"),
                ParsedReceiptItem(name: "  ", quantity: 1, amountMinor: 1606, sourceLine: "BEEF BANANA SHANK $16.06 F")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 324,
            totalMinor: 1651,
            unassignedAmountLines: []
        )

        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        XCTAssertEqual(vm.parsedReceipt.items.map(\.name), ["思念猪肉芹菜水饺", "BEEF BANANA SHANK $16.06 F"], "空名字回退到 OCR 原文，其余原样保留")
        XCTAssertEqual(vm.parsedReceipt.items.map(\.sourceLine), ["SYNEAR DUMPLING PORK CELERY $3.69 F", "BEEF BANANA SHANK $16.06 F"])
    }

    func testItemAccessorsAreSafeAfterRemovingRows() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00"),
                ParsedReceiptItem(name: "Bread", quantity: 1, amountMinor: 300, sourceLine: "Bread 3.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 800,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)
        let removedIndex = 1

        vm.removeItem(at: removedIndex)

        XCTAssertEqual(vm.itemName(at: removedIndex), "")
        XCTAssertEqual(vm.itemSourceLine(at: removedIndex), "")
        XCTAssertEqual(vm.itemAmountMinor(at: removedIndex), 0)
    }

    func testAddAndRemoveItemsForManualCorrection() {
        let parsed = ParsedReceipt(
            merchantName: "Store",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Milk", quantity: 1, amountMinor: 500, sourceLine: "Milk 5.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 700,
            unassignedAmountLines: []
        )
        let vm = ReceiptReviewViewModel(parsedReceipt: parsed)

        vm.addItem()
        vm.updateItemName(at: 1, text: "Bread")
        vm.updateItemAmount(at: 1, text: "2")

        XCTAssertEqual(vm.parsedReceipt.items.map(\.name), ["Milk", "Bread"])
        XCTAssertEqual(vm.parsedReceipt.items.map(\.amountMinor), [500, 200])
        XCTAssertTrue(vm.isValid)

        vm.removeItem(at: 0)

        XCTAssertEqual(vm.parsedReceipt.items.map(\.name), ["Bread"])
        XCTAssertFalse(vm.isValid)
    }

    func testExistingReceiptInitializerBuildsEditableParsedReceipt() {
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Cafe",
            date: Date(timeIntervalSince1970: 1780876800),
            currency: .usd,
            payerPersonId: UUID(),
            source: .manual,
            rawTotalMinor: 1800,
            taxMinor: 100,
            tipMinor: 200,
            discountMinor: 50,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 1000, sourceLineReference: "Coffee 10.00")
        let toast = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Toast", quantity: 1, amountMinor: 550, sourceLineReference: nil)

        let vm = ReceiptReviewViewModel(receipt: receipt, items: [coffee, toast])

        XCTAssertEqual(vm.parsedReceipt.merchantName, "Cafe")
        XCTAssertEqual(vm.parsedReceipt.dateISO8601, "2026-06-08")
        XCTAssertEqual(vm.parsedReceipt.currency, .usd)
        XCTAssertEqual(vm.parsedReceipt.taxMinor, 100)
        XCTAssertEqual(vm.parsedReceipt.tipMinor, 200)
        XCTAssertEqual(vm.parsedReceipt.discountMinor, 50)
        XCTAssertEqual(vm.parsedReceipt.totalMinor, 1800)
        XCTAssertEqual(vm.parsedReceipt.items.map(\.name), ["Coffee", "Toast"])
        XCTAssertEqual(vm.parsedReceipt.items.map(\.amountMinor), [1000, 550])
        XCTAssertEqual(vm.parsedReceipt.items.map(\.sourceLine), ["Coffee 10.00", "Toast"])
    }
}
