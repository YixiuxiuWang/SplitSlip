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
        XCTAssertEqual(vm.validationDetailMessage, "项目 $5.00，总额 $6.00")
        XCTAssertEqual(
            vm.reconciliationHint,
            "没有标红的项目。差的钱可能是漏掉的一行，或汇总里的税费/优惠，对照小票从上往下核。"
        )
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
        XCTAssertEqual(vm.reconciliationHint?.contains("已标红"), true)
        XCTAssertEqual(vm.itemSuspectReasonText(at: 1), "价格没读出来，请照小票补填")
        XCTAssertNil(vm.itemSuspectReasonText(at: 0))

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
        XCTAssertEqual(ItemIconProvider.classification(for: "牛香蕉腱 BEEF BANANA SHANK").kind, .meat)
        XCTAssertEqual(ItemIconProvider.classification(for: "有机香蕉 2619 ORG BANANAS").kind, .fruit)
        XCTAssertEqual(ItemIconProvider.classification(for: "可乐 COLA").kind, .drink)
        XCTAssertEqual(ItemIconProvider.classification(for: "大米 RICE 5 LB").kind, .staple)
        XCTAssertEqual(ItemIconProvider.classification(for: "酱油 SOY SAUCE").kind, .condiment)
        XCTAssertNil(ItemIconProvider.classification(for: "Mystery Item").kind, "认不出就进其他，不许猜类")
        XCTAssertNil(ItemIconProvider.classification(for: "蛋糕 CHEESECAKE").kind, "甜点不硬塞进主食")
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

    // MARK: - 分类

    /// 只有用户亲手动下拉框才算"用户选的"，才写进商家记忆。
    func testSelectingCategoryRecordsItAsAUserFact() {
        let recorded = CategoryChoiceSpy()
        let vm = ReceiptReviewViewModel(
            parsedReceipt: ParsedReceipt(
                merchantName: "Target T-2871",
                dateISO8601: "2026-07-24",
                currency: .usd,
                items: [ParsedReceiptItem(name: "牛奶", quantity: 1, amountMinor: 399, sourceLine: "MILK")],
                taxMinor: 0,
                tipMinor: 0,
                discountMinor: 0,
                totalMinor: 399,
                unassignedAmountLines: [],
                category: .groceries
            ),
            recordUserCategoryChoice: { category, merchant in recorded.record(category, merchant) }
        )

        vm.selectCategory(.home)
        XCTAssertEqual(vm.parsedReceipt.category, .home)
        XCTAssertTrue(recorded.entries.isEmpty, "选的那一刻不落盘：商家名可能还是 OCR 原文")

        // 用户接着把 OCR 读错的商家名改对，然后才进分账
        vm.parsedReceipt.merchantName = "Target"
        vm.commitUserCategoryChoiceIfNeeded()

        XCTAssertEqual(recorded.entries.count, 1)
        XCTAssertEqual(recorded.entries.first?.category, .home)
        XCTAssertEqual(recorded.entries.first?.merchant, "Target", "要记在最终的商家名下")
    }

    /// 没动过下拉框就什么都不记——自动填上的分类不是用户的主张。
    func testCommitRecordsNothingWhenUserNeverPicked() {
        let recorded = CategoryChoiceSpy()
        let vm = ReceiptReviewViewModel(
            parsedReceipt: ParsedReceipt(
                merchantName: "Costco",
                dateISO8601: "2026-07-24",
                currency: .usd,
                items: [],
                taxMinor: 0,
                tipMinor: 0,
                discountMinor: 0,
                totalMinor: 0,
                unassignedAmountLines: [],
                category: .groceries
            ),
            recordUserCategoryChoice: { category, merchant in recorded.record(category, merchant) }
        )

        vm.commitUserCategoryChoiceIfNeeded()

        XCTAssertFalse(vm.didUserPickCategory)
        XCTAssertTrue(recorded.entries.isEmpty)
    }

    /// 选中的还是原来那个＝没改，别记。
    func testSelectingTheSameCategoryRecordsNothing() {
        let recorded = CategoryChoiceSpy()
        let vm = ReceiptReviewViewModel(
            parsedReceipt: ParsedReceipt(
                merchantName: "Costco",
                dateISO8601: "2026-07-24",
                currency: .usd,
                items: [],
                taxMinor: 0,
                tipMinor: 0,
                discountMinor: 0,
                totalMinor: 0,
                unassignedAmountLines: [],
                category: .groceries
            ),
            recordUserCategoryChoice: { category, merchant in recorded.record(category, merchant) }
        )

        vm.selectCategory(.groceries)
        vm.commitUserCategoryChoiceIfNeeded()

        XCTAssertFalse(vm.didUserPickCategory)
        XCTAssertTrue(recorded.entries.isEmpty)
    }

    // MARK: - 补录小费

    /// 餐厅票：项目 $84.00 + 税 $7.74 = 总额 $91.74，票面没有小费。
    private func restaurantViewModel() -> ReceiptReviewViewModel {
        ReceiptReviewViewModel(parsedReceipt: ParsedReceipt(
            merchantName: "Sushi Gen",
            dateISO8601: "2026-07-20",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Sashimi", quantity: 1, amountMinor: 4_200, sourceLine: "SASHIMI 42.00"),
                ParsedReceiptItem(name: "Udon", quantity: 1, amountMinor: 2_400, sourceLine: "UDON 24.00"),
                ParsedReceiptItem(name: "Beer", quantity: 2, amountMinor: 1_800, sourceLine: "BEER 18.00")
            ],
            taxMinor: 774,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 9_174,
            unassignedAmountLines: [],
            category: .dining
        ))
    }

    /// 加小费不能把"继续分账"卡住：票面对账用的还是票面数字。
    func testCustomTipRaisesPayableTotalWithoutBreakingValidation() {
        let vm = restaurantViewModel()
        XCTAssertTrue(vm.isValid)
        XCTAssertEqual(vm.customTipMinor, 0)
        XCTAssertEqual(vm.payableTotalMinor, 9_174)

        vm.selectTipBasisPoints(2_000)

        XCTAssertTrue(vm.isValid)
        XCTAssertFalse(vm.hasTotalMismatch)
        XCTAssertEqual(vm.customTipMinor, 1_680)
        XCTAssertEqual(vm.parsedReceipt.totalMinor, 9_174)
        XCTAssertEqual(vm.payableTotalMinor, 10_854)
        XCTAssertEqual(vm.tipFormulaText, "税前小计 $84.00 × 20% = $16.80")
    }

    func testTipBaseSwitchUsesPostTaxTotal()  {
        let vm = restaurantViewModel()
        vm.selectTipBasisPoints(2_000)
        vm.setTipBase(.postTax)

        XCTAssertEqual(vm.tipBaseMinor, 9_174)
        XCTAssertEqual(vm.customTipMinor, 1_835)
        XCTAssertEqual(vm.parsedReceipt.customTip?.base, .postTax)
    }

    /// 选了比例之后再改项目金额，小费要跟着重算。
    func testPercentageTipFollowsItemEdits() {
        let vm = restaurantViewModel()
        vm.selectTipBasisPoints(1_800)
        XCTAssertEqual(vm.customTipMinor, 1_512)

        vm.updateItemAmount(at: 0, text: "52.00")

        XCTAssertEqual(vm.tipBaseMinor, 9_400)
        XCTAssertEqual(vm.customTipMinor, 1_692)
    }

    /// 手填的金额是最终答案，不会被项目改动冲掉。
    func testManualTipAmountDoesNotFollowItemEdits() {
        let vm = restaurantViewModel()
        vm.updateCustomTipAmount(text: "20.00")
        XCTAssertNil(vm.selectedTipBasisPoints)
        XCTAssertEqual(vm.customTipMinor, 2_000)

        vm.updateItemAmount(at: 0, text: "52.00")

        XCTAssertEqual(vm.customTipMinor, 2_000)
        XCTAssertEqual(vm.payableTotalMinor, 11_174)
    }

    func testCustomPercentAndClearing() {
        let vm = restaurantViewModel()
        vm.updateCustomTipPercent(text: "17.5")
        XCTAssertEqual(vm.selectedTipBasisPoints, 1_750)
        XCTAssertEqual(vm.customTipMinor, 1_470)
        XCTAssertEqual(vm.customTipPercentText, "17.5")

        vm.selectTipBasisPoints(nil)
        XCTAssertNil(vm.parsedReceipt.customTip)
        XCTAssertEqual(vm.customTipMinor, 0)
        XCTAssertEqual(vm.payableTotalMinor, 9_174)
    }

    /// 存的时候小费并进 tip/总额，重新编辑时要能原样拆回来。
    func testCustomTipRoundTripsThroughSavedReceipt() {
        let vm = restaurantViewModel()
        vm.selectTipBasisPoints(2_000)
        let me = Person(id: UUID(), name: "我", themeColorHex: "#000000", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))

        let saved = SplitMatrixViewModel(
            parsedReceipt: vm.parsedReceipt,
            payer: me,
            people: [me],
            source: .photo
        ).receipt

        XCTAssertEqual(saved?.tipMinor, 1_680)
        XCTAssertEqual(saved?.rawTotalMinor, 10_854)
        XCTAssertEqual(saved?.printedTipMinor, 0)
        XCTAssertEqual(saved?.customTip?.basisPoints, 2_000)

        let reopened = ReceiptReviewViewModel(receipt: saved!, items: [])
        XCTAssertEqual(reopened.parsedReceipt.tipMinor, 0)
        XCTAssertEqual(reopened.parsedReceipt.totalMinor, 9_174)
        XCTAssertEqual(reopened.customTipMinor, 1_680)
        XCTAssertEqual(reopened.selectedTipBasisPoints, 2_000)
        XCTAssertEqual(reopened.payableTotalMinor, 10_854)
    }

    /// "这顿我给 20 块"——不走比例，直接选整数金额。
    func testFlatAmountPresetIsAFirstClassPath() {
        let vm = restaurantViewModel()
        XCTAssertEqual(vm.tipMode, .percent)
        XCTAssertEqual(vm.tipPresetAmountsMinor, [500, 1_000, 1_500, 2_000])

        vm.selectTipAmount(2_000)

        XCTAssertEqual(vm.tipMode, .amount)
        XCTAssertEqual(vm.customTipMinor, 2_000)
        XCTAssertNil(vm.selectedTipBasisPoints)
        XCTAssertTrue(vm.isTipAmountSelected(2_000))
        XCTAssertFalse(vm.isTipAmountSelected(1_000))
        XCTAssertFalse(vm.isNoTipSelected)
        XCTAssertEqual(vm.payableTotalMinor, 11_174)
        XCTAssertTrue(vm.isValid)
    }

    func testAmountPresetTitlesAreCompactAndCurrencyAware() {
        let vm = restaurantViewModel()
        XCTAssertEqual(vm.tipAmountTitle(2_000), "$20")
        XCTAssertEqual(vm.tipAmountTitle(1_250), "$12.50")

        vm.parsedReceipt.currency = .rmb
        XCTAssertEqual(vm.tipPresetAmountsMinor, [1_000, 2_000, 5_000, 10_000])
        XCTAssertEqual(vm.tipAmountTitle(5_000), "¥50")
    }

    /// 切换给法不能让钱凭空变：比例 → 金额把算出来的数额定住。
    func testSwitchingToAmountModeFreezesTheComputedTip() {
        let vm = restaurantViewModel()
        vm.selectTipBasisPoints(2_000)
        XCTAssertEqual(vm.customTipMinor, 1_680)

        vm.setTipMode(.amount)

        XCTAssertEqual(vm.customTipMinor, 1_680)
        XCTAssertNil(vm.selectedTipBasisPoints)
        vm.updateItemAmount(at: 0, text: "52.00")
        XCTAssertEqual(vm.customTipMinor, 1_680, "定住之后不再跟着项目走")
    }

    /// 金额 → 比例：反推出等价百分比，金额保持不变。
    func testSwitchingToPercentModeDerivesEquivalentPercent() {
        let vm = restaurantViewModel()
        vm.selectTipAmount(2_000)

        vm.setTipMode(.percent)

        // $20 / $84.00 = 23.81%
        XCTAssertEqual(vm.selectedTipBasisPoints, 2_381)
        XCTAssertEqual(vm.customTipMinor, 2_000)
        XCTAssertEqual(vm.customTipPercentText, "23.81")
        XCTAssertEqual(vm.payableTotalMinor, 11_174)
    }

    /// 反推比例时金额一分不动：$300 的账给 $20，等价比例是 6.67%，按 6.67%
    /// 回算是 $20.01——不能让切一下模式就多收一分钱。
    func testSwitchingToPercentKeepsTheExactAmountToTheCent() {
        let vm = ReceiptReviewViewModel(parsedReceipt: ParsedReceipt(
            merchantName: "Steakhouse",
            dateISO8601: "2026-07-20",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Wagyu", quantity: 1, amountMinor: 30_000, sourceLine: "WAGYU 300.00")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 30_000,
            unassignedAmountLines: []
        ))
        vm.selectTipAmount(2_000)

        vm.setTipMode(.percent)

        XCTAssertEqual(vm.selectedTipBasisPoints, 667)
        XCTAssertEqual(vm.customTipMinor, 2_000)
        XCTAssertEqual(vm.payableTotalMinor, 32_000)
    }

    /// 项目金额全是 0 时反推不出比例。这时不能切过去——切了以后比例面板什么都
    /// 不选、比例框空着，钱却还在实付合计里，而且再也切不回来。
    func testSwitchingToPercentIsRefusedWhenThereIsNoBase() {
        let vm = ReceiptReviewViewModel(parsedReceipt: ParsedReceipt(
            merchantName: "淡墨小票",
            dateISO8601: "2026-07-20",
            currency: .usd,
            items: [ParsedReceiptItem(name: "读不出来", quantity: 1, amountMinor: 0, sourceLine: "???")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: []
        ))
        vm.selectTipAmount(2_000)

        vm.setTipMode(.percent)

        XCTAssertEqual(vm.tipMode, .amount, "反推不出比例就别切，留在金额面板上钱还看得见")
        XCTAssertEqual(vm.customTipMinor, 2_000)
        XCTAssertTrue(vm.isTipAmountSelected(2_000))

        // 把项目金额补对之后，再切就能切了——不是死状态。
        vm.updateItemAmount(at: 0, text: "84.00")
        vm.setTipMode(.percent)
        XCTAssertEqual(vm.tipMode, .percent)
        XCTAssertEqual(vm.selectedTipBasisPoints, 2_381)
        XCTAssertEqual(vm.customTipMinor, 2_000)
    }

    /// 输入框里粘进一串天文数字不能把 App 打崩。
    func testAbsurdInputsAreClampedInsteadOfCrashing() {
        let vm = restaurantViewModel()
        vm.updateCustomTipPercent(text: "99999999999999")
        XCTAssertEqual(vm.selectedTipBasisPoints, TipCalculator.maxBasisPoints)
        XCTAssertEqual(vm.customTipMinor, TipCalculator.tipMinor(baseMinor: 8_400, basisPoints: TipCalculator.maxBasisPoints))

        vm.updateCustomTipAmount(text: "99999999999999")
        XCTAssertEqual(vm.customTipMinor, TipCalculator.maxTipMinor)
        XCTAssertTrue(vm.payableTotalMinor > 0)
    }

    func testSwitchingModesWithoutATipKeepsItEmpty() {
        let vm = restaurantViewModel()
        vm.setTipMode(.amount)
        XCTAssertTrue(vm.isNoTipSelected)
        XCTAssertEqual(vm.customTipMinor, 0)

        vm.setTipMode(.percent)
        XCTAssertTrue(vm.isNoTipSelected)
        XCTAssertEqual(vm.payableTotalMinor, 9_174)
    }

    /// 逐字敲 "20.5"：中间态 "20." 不能把小数点吞掉，否则下一个键就成了 $205。
    func testTypingDecimalsCharacterByCharacter() {
        let vm = restaurantViewModel()
        vm.updateCustomTipAmount(text: "2")
        XCTAssertEqual(vm.customTipMinor, 200)
        vm.updateCustomTipAmount(text: "20")
        XCTAssertEqual(vm.customTipMinor, 2_000)
        vm.updateCustomTipAmount(text: "20.")
        XCTAssertEqual(vm.customTipMinor, 2_000)
        vm.updateCustomTipAmount(text: "20.5")
        XCTAssertEqual(vm.customTipMinor, 2_050)

        vm.updateCustomTipPercent(text: "17.")
        XCTAssertEqual(vm.selectedTipBasisPoints, 1_700)
        vm.updateCustomTipPercent(text: "17.5")
        XCTAssertEqual(vm.selectedTipBasisPoints, 1_750)
    }

    /// 金额框清空＝不给小费，而不是留着上一个数字。
    func testClearingTheAmountFieldRemovesTheTip() {
        let vm = restaurantViewModel()
        vm.selectTipAmount(2_000)
        vm.updateCustomTipAmount(text: "")

        XCTAssertTrue(vm.isNoTipSelected)
        XCTAssertEqual(vm.customTipMinor, 0)
        XCTAssertEqual(vm.customTipAmountText, "0.00")
    }

    /// 手填金额也要能存下来、再打开时还在"按金额"这一档。
    func testFlatAmountRoundTripsThroughSavedReceipt() {
        let vm = restaurantViewModel()
        vm.selectTipAmount(2_000)
        let me = Person(id: UUID(), name: "我", themeColorHex: "#000000", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))

        let saved = SplitMatrixViewModel(
            parsedReceipt: vm.parsedReceipt,
            payer: me,
            people: [me],
            source: .photo
        ).receipt

        XCTAssertEqual(saved?.tipMinor, 2_000)
        XCTAssertEqual(saved?.rawTotalMinor, 11_174)
        XCTAssertEqual(saved?.customTip?.displayLabel, "小费")

        let reopened = ReceiptReviewViewModel(receipt: saved!, items: [])
        XCTAssertEqual(reopened.tipMode, .amount)
        XCTAssertEqual(reopened.customTipMinor, 2_000)
        XCTAssertNil(reopened.selectedTipBasisPoints)
    }

    /// 票面本来就有费用（CRV / 服务费）时，补录的小费叠加在它之上，两笔不互相吞。
    func testCustomTipAddsOnTopOfPrintedFees() {
        let vm = ReceiptReviewViewModel(parsedReceipt: ParsedReceipt(
            merchantName: "Bistro",
            dateISO8601: "2026-07-20",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Pasta", quantity: 1, amountMinor: 2_000, sourceLine: "PASTA 20.00")],
            taxMinor: 0,
            tipMinor: 300,
            discountMinor: 0,
            totalMinor: 2_300,
            unassignedAmountLines: []
        ))
        vm.selectTipBasisPoints(1_500)

        XCTAssertEqual(vm.parsedReceipt.tipMinor, 300)
        XCTAssertEqual(vm.customTipMinor, 300)
        XCTAssertEqual(vm.parsedReceipt.payableTipMinor, 600)
        XCTAssertEqual(vm.payableTotalMinor, 2_600)
        XCTAssertTrue(vm.isValid)
    }
}

/// 记录分类选择的探针。用 class 而不是捕获的 var：注入的闭包是 @Sendable，
/// Swift 6 不允许在里面改捕获的局部变量。
private final class CategoryChoiceSpy: @unchecked Sendable {
    private(set) var entries: [(category: ReceiptCategory, merchant: String)] = []

    func record(_ category: ReceiptCategory, _ merchant: String) {
        entries.append((category, merchant))
    }
}
