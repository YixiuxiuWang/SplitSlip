import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class SplitMatrixViewModelTests: XCTestCase {
    func testNewSplitDefaultsEveryPersonOnEveryItem() {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [item], people: [alice, bob])

        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 250)
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: bob.id), 250)
    }

    func testNewSplitDefaultsEveryPersonAsActiveParticipant() {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [item], people: [alice, bob])

        XCTAssertEqual(vm.activePeople.map(\.id), [alice.id, bob.id])
        XCTAssertTrue(vm.isParticipantActive(alice))
        XCTAssertTrue(vm.isParticipantActive(bob))
    }

    func testTogglingParticipantRemovesAndRestoresThemForEveryItem() {
        let receiptId = UUID()
        let milk = ReceiptItem(id: UUID(), receiptId: receiptId, name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "咖啡", quantity: 1, amountMinor: 900, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [milk, coffee], people: [alice, bob])

        vm.toggleParticipant(bob)

        XCTAssertEqual(vm.activePeople.map(\.id), [alice.id])
        XCTAssertEqual(vm.shareAmount(itemId: milk.id, personId: alice.id), 500)
        XCTAssertNil(vm.shareAmount(itemId: milk.id, personId: bob.id))
        XCTAssertEqual(vm.shareAmount(itemId: coffee.id, personId: alice.id), 900)
        XCTAssertNil(vm.shareAmount(itemId: coffee.id, personId: bob.id))

        vm.toggleParticipant(bob)

        XCTAssertEqual(vm.activePeople.map(\.id), [alice.id, bob.id])
        XCTAssertEqual(vm.shareAmount(itemId: milk.id, personId: alice.id), 250)
        XCTAssertEqual(vm.shareAmount(itemId: milk.id, personId: bob.id), 250)
        XCTAssertEqual(vm.shareAmount(itemId: coffee.id, personId: alice.id), 450)
        XCTAssertEqual(vm.shareAmount(itemId: coffee.id, personId: bob.id), 450)
    }

    func testTogglingParticipantDoesNotRemoveLastActiveParticipant() {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let vm = SplitMatrixViewModel(items: [item], people: [alice])

        vm.toggleParticipant(alice)

        XCTAssertEqual(vm.activePeople.map(\.id), [alice.id])
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 500)
    }

    func testTogglingSelectedPersonRemovesAndRestoresShare() {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let vm = SplitMatrixViewModel(items: [item], people: [alice])

        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 500)

        vm.toggle(person: alice, for: item)
        XCTAssertNil(vm.shareAmount(itemId: item.id, personId: alice.id))

        vm.toggle(person: alice, for: item)
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 500)
    }

    func testRMBReceiptFormatsItemAndShareAmountsAsRMB() throws {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "豆浆", quantity: 1, amountMinor: 800, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let vm = SplitMatrixViewModel(items: [item], people: [alice], currency: .rmb)

        XCTAssertEqual(vm.itemAmountDisplayString(for: item), "¥8.00")
        XCTAssertEqual(try XCTUnwrap(vm.shareAmountDisplayString(itemId: item.id, personId: alice.id)), "¥8.00")
    }

    func testAddPersonAppendsNewPersonDefaultsIntoAllItemsAndIgnoresDuplicates() {
        let item = ReceiptItem(id: UUID(), receiptId: UUID(), name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [item], people: [alice])

        vm.addPerson(bob)
        vm.addPerson(bob)

        XCTAssertEqual(vm.people.map(\.id), [alice.id, bob.id])
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 250)
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: bob.id), 250)
    }

    func testTotalShareAmountSumsDefaultSelectedItemsForPerson() {
        let receiptId = UUID()
        let milk = ReceiptItem(id: UUID(), receiptId: receiptId, name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "咖啡", quantity: 1, amountMinor: 900, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [milk, coffee], people: [alice, bob])

        XCTAssertEqual(vm.totalShareAmount(for: alice.id), 700)
        XCTAssertEqual(vm.totalShareAmount(for: bob.id), 700)
    }

    func testSettingParticipationRebalancesItemForDragSelection() {
        let receiptId = UUID()
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [item], people: [alice, bob])

        vm.setParticipation(person: bob, for: item, isSelected: false)

        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 500)
        XCTAssertNil(vm.shareAmount(itemId: item.id, personId: bob.id))

        vm.setParticipation(person: bob, for: item, isSelected: true)

        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 250)
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: bob.id), 250)
    }

    func testTogglingPersonForAllItemsUpdatesWholeColumn() {
        let receiptId = UUID()
        let milk = ReceiptItem(id: UUID(), receiptId: receiptId, name: "牛奶", quantity: 1, amountMinor: 500, sourceLineReference: nil)
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "咖啡", quantity: 1, amountMinor: 900, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [milk, coffee], people: [alice, bob])

        vm.toggleAllItems(for: bob)

        XCTAssertNil(vm.shareAmount(itemId: milk.id, personId: bob.id))
        XCTAssertNil(vm.shareAmount(itemId: coffee.id, personId: bob.id))
        XCTAssertEqual(vm.totalShareAmount(for: alice.id), 1400)

        vm.toggleAllItems(for: bob)

        XCTAssertEqual(vm.shareAmount(itemId: milk.id, personId: bob.id), 250)
        XCTAssertEqual(vm.shareAmount(itemId: coffee.id, personId: bob.id), 450)
    }

    func testParsedReceiptInitializerBuildsSelfPaidReceiptDraft() throws {
        let payer = Person(id: UUID(), name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#5C96B1", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let parsedReceipt = ParsedReceipt(
            merchantName: "早市",
            dateISO8601: "2026-06-07",
            currency: .rmb,
            items: [
                ParsedReceiptItem(name: "包子", quantity: 1, amountMinor: 750, sourceLine: "包子 7.50"),
                ParsedReceiptItem(name: "豆浆", quantity: 1, amountMinor: 500, sourceLine: "豆浆 5.00")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1250,
            unassignedAmountLines: []
        )

        let vm = SplitMatrixViewModel(parsedReceipt: parsedReceipt, payer: payer, people: [payer, alice], source: .manual)

        let receipt = try XCTUnwrap(vm.receipt)
        XCTAssertEqual(receipt.merchantName, "早市")
        XCTAssertEqual(receipt.currency, .rmb)
        XCTAssertEqual(receipt.payerPersonId, payer.id)
        XCTAssertEqual(receipt.source, .manual)
        XCTAssertEqual(vm.items.map(\.receiptId), [receipt.id, receipt.id])
        XCTAssertEqual(vm.items.map(\.name), ["包子", "豆浆"])
        XCTAssertEqual(vm.items.map(\.amountMinor), [750, 500])
        XCTAssertEqual(vm.items.map(\.sourceLineReference), ["包子 7.50", "豆浆 5.00"])
        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: payer.id), 375)
        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: alice.id), 375)
    }

    func testParsedReceiptInitializerKeepsSummaryAdjustmentsOffEditableItemRows() throws {
        let payer = Person(id: UUID(), name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#5C96B1", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let parsedReceipt = ParsedReceipt(
            merchantName: "Coffee Shop",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Latte", quantity: 1, amountMinor: 1000, sourceLine: "Latte 10.00")
            ],
            taxMinor: 80,
            tipMinor: 120,
            discountMinor: 300,
            totalMinor: 900,
            unassignedAmountLines: ["COUPON -3.00"]
        )

        let vm = SplitMatrixViewModel(parsedReceipt: parsedReceipt, payer: payer, people: [payer, alice], source: .upload)

        let receipt = try XCTUnwrap(vm.receipt)
        XCTAssertEqual(vm.items.map(\.name), ["Latte"])
        XCTAssertEqual(vm.items.map(\.amountMinor), [1000])
        XCTAssertEqual(receipt.taxMinor, 80)
        XCTAssertEqual(receipt.tipMinor, 120)
        XCTAssertEqual(receipt.discountMinor, 300)
    }

    func testParsedReceiptInitializerKeepsItemNamesAndPreservesSourceLines() {
        let payer = Person(id: UUID(), name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let parsedReceipt = ParsedReceipt(
            merchantName: "99 Ranch",
            dateISO8601: "2026-05-05",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "伊利巧乐兹经典蓝莓", quantity: 1, amountMinor: 549, sourceLine: "YILI QIAOLEZI CLASSIC BLUBRRY $5.49 F"),
                ParsedReceiptItem(name: "", quantity: 1, amountMinor: 3947, sourceLine: "NATURAL PORK LOIN ROAST-BON $39.47 F")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 4496,
            unassignedAmountLines: []
        )

        let vm = SplitMatrixViewModel(parsedReceipt: parsedReceipt, payer: payer, people: [payer], source: .photo)

        XCTAssertEqual(vm.items.map(\.name), ["伊利巧乐兹经典蓝莓", "NATURAL PORK LOIN ROAST-BON $39.47 F"], "空名字回退到 OCR 原文，其余原样保留")
        XCTAssertEqual(vm.items.map(\.sourceLineReference), ["YILI QIAOLEZI CLASSIC BLUBRRY $5.49 F", "NATURAL PORK LOIN ROAST-BON $39.47 F"])
    }

    func testTotalShareAmountIncludesAutomaticSummaryAdjustments() {
        let payer = Person(id: UUID(), name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#5C96B1", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let parsedReceipt = ParsedReceipt(
            merchantName: "Coffee Shop",
            dateISO8601: "2026-06-07",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "Latte", quantity: 1, amountMinor: 1000, sourceLine: "Latte 10.00")
            ],
            taxMinor: 80,
            tipMinor: 120,
            discountMinor: 300,
            totalMinor: 900,
            unassignedAmountLines: ["COUPON -3.00"]
        )
        let vm = SplitMatrixViewModel(parsedReceipt: parsedReceipt, payer: payer, people: [payer, alice], source: .upload)

        for item in vm.items {
            vm.setParticipation(person: payer, for: item, isSelected: false)
        }

        XCTAssertEqual(vm.totalShareAmount(for: alice.id), 900)
    }

    func testExistingReceiptInitializerLoadsReceiptItemsAndShares() throws {
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Cafe",
            date: Date(timeIntervalSince1970: 100),
            currency: .usd,
            payerPersonId: UUID(),
            source: .manual,
            rawTotalMinor: 1600,
            taxMinor: 100,
            tipMinor: 100,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 1400, sourceLineReference: nil)
        let unrelatedItem = ReceiptItem(id: UUID(), receiptId: UUID(), name: "Other", quantity: 1, amountMinor: 900, sourceLineReference: nil)
        let aliceShare = ItemShare(id: UUID(), receiptItemId: coffee.id, personId: alice.id, amountMinor: 700, isManualOverride: false)
        let bobShare = ItemShare(id: UUID(), receiptItemId: coffee.id, personId: bob.id, amountMinor: 700, isManualOverride: false)
        let unrelatedShare = ItemShare(id: UUID(), receiptItemId: unrelatedItem.id, personId: alice.id, amountMinor: 900, isManualOverride: false)

        let vm = SplitMatrixViewModel(
            receipt: receipt,
            allItems: [coffee, unrelatedItem],
            allShares: [aliceShare, bobShare, unrelatedShare],
            people: [alice, bob]
        )

        XCTAssertEqual(vm.receipt?.id, receiptId)
        XCTAssertEqual(vm.items.map(\.id), [coffee.id])
        XCTAssertEqual(vm.shares.map(\.id), [aliceShare.id, bobShare.id])
        XCTAssertEqual(vm.totalShareAmount(for: alice.id), 800)
        XCTAssertEqual(vm.totalShareAmount(for: bob.id), 800)
    }

    func testManualShareAmountDistributesRemainingAmountToNonManualShares() throws {
        let receiptId = UUID()
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Dinner", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [item], people: [alice, bob])

        XCTAssertTrue(vm.updateManualShareAmount(item: item, person: alice, text: "7.00"))

        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: alice.id), 700)
        XCTAssertEqual(vm.shareAmount(itemId: item.id, personId: bob.id), 300)
        XCTAssertEqual(vm.shares.filter { $0.receiptItemId == item.id }.reduce(0) { $0 + $1.amountMinor }, 1000)
        XCTAssertTrue(try XCTUnwrap(vm.shares.first { $0.receiptItemId == item.id && $0.personId == alice.id }).isManualOverride)
        XCTAssertFalse(try XCTUnwrap(vm.shares.first { $0.receiptItemId == item.id && $0.personId == bob.id }).isManualOverride)
    }

    func testManualShareAmountRejectsOverAllocationAndKeepsExistingShares() {
        let receiptId = UUID()
        let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: "Dinner", quantity: 1, amountMinor: 1000, sourceLineReference: nil)
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let vm = SplitMatrixViewModel(items: [item], people: [alice, bob])
        let originalShares = vm.shares

        XCTAssertFalse(vm.updateManualShareAmount(item: item, person: alice, text: "12.00"))

        XCTAssertEqual(vm.shares, originalShares)
    }

    func testEditingParsedReceiptPreservesReceiptIdentityAndRebalancesExistingParticipants() throws {
        let receiptId = UUID()
        let itemId = UUID()
        let payer = Person(id: UUID(), name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let existingReceipt = Receipt(
            id: receiptId,
            merchantName: "Cafe",
            date: Date(timeIntervalSince1970: 100),
            currency: .usd,
            payerPersonId: payer.id,
            source: .manual,
            rawTotalMinor: 1400,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let existingItem = ReceiptItem(id: itemId, receiptId: receiptId, name: "Coffee", quantity: 1, amountMinor: 1400, sourceLineReference: nil)
        let parsedReceipt = ParsedReceipt(
            merchantName: "Cafe Updated",
            dateISO8601: "2026-06-08",
            currency: .usd,
            items: [ParsedReceiptItem(name: "Coffee Large", quantity: 1, amountMinor: 1600, sourceLine: "Coffee Large 16.00")],
            taxMinor: 100,
            tipMinor: 100,
            discountMinor: 0,
            totalMinor: 1800,
            unassignedAmountLines: []
        )

        let vm = SplitMatrixViewModel(
            parsedReceipt: parsedReceipt,
            payer: bob,
            people: [payer, alice, bob],
            source: .upload,
            existingReceipt: existingReceipt,
            existingItems: [existingItem],
            existingShares: [
                ItemShare(id: UUID(), receiptItemId: itemId, personId: alice.id, amountMinor: 700, isManualOverride: false),
                ItemShare(id: UUID(), receiptItemId: itemId, personId: bob.id, amountMinor: 700, isManualOverride: false)
            ],
            itemRowIdentifiers: [itemId]
        )

        let receipt = try XCTUnwrap(vm.receipt)
        XCTAssertEqual(receipt.id, receiptId)
        XCTAssertEqual(receipt.createdAt, existingReceipt.createdAt)
        XCTAssertEqual(receipt.source, .manual)
        XCTAssertEqual(receipt.payerPersonId, bob.id)
        XCTAssertEqual(receipt.rawTotalMinor, 1800)
        XCTAssertEqual(receipt.taxMinor, 100)
        XCTAssertEqual(vm.items.map(\.id), [itemId])
        XCTAssertEqual(vm.items.map(\.name), ["Coffee Large"])
        XCTAssertEqual(vm.shareAmount(itemId: itemId, personId: alice.id), 800)
        XCTAssertEqual(vm.shareAmount(itemId: itemId, personId: bob.id), 800)
    }

    // MARK: - 按上次的分法预填

    /// 每周买的东西固定：连着两周咖啡都记在 Alice 头上，第三周开局就该已经分好，
    /// 用户只需要复核。没历史的项目照旧均摊，两种可以同处一张票。
    func testNewSplitPrefillsHabitualItemsFromHistory() {
        let (alice, bob) = (Self.alice, Self.bob)
        let history = Self.historyWhereCoffeeIsAlwaysAlices(alice: alice, bob: bob)
        let parsedReceipt = Self.parsedReceipt(items: [("咖啡", 1_000), ("面包", 600), ("头一回买的酸奶", 400)], totalMinor: 2_000)

        let vm = SplitMatrixViewModel(
            parsedReceipt: parsedReceipt,
            payer: alice,
            people: [alice, bob],
            source: .photo,
            defaultParticipants: [alice, bob],
            history: history
        )

        let (coffee, bread, yogurt) = (vm.items[0], vm.items[1], vm.items[2])
        XCTAssertEqual(vm.shareAmount(itemId: coffee.id, personId: alice.id), 1_000, "咖啡按上次：Alice 独担")
        XCTAssertNil(vm.shareAmount(itemId: coffee.id, personId: bob.id))
        XCTAssertEqual(vm.shareAmount(itemId: bread.id, personId: alice.id), 300, "面包上次两人分，金额按本次的价现算")
        XCTAssertEqual(vm.shareAmount(itemId: bread.id, personId: bob.id), 300)
        XCTAssertEqual(vm.shareAmount(itemId: yogurt.id, personId: alice.id), 200, "没见过的项目回落到均摊")
        XCTAssertEqual(vm.shareAmount(itemId: yogurt.id, personId: bob.id), 200)
    }

    /// 预填要自报家门，而且只标注和"全员均摊"不一样的那几行——面包本来就是均摊，
    /// 再挂个"按上次"只会把真正要看的咖啡淹掉。
    func testOnlyPrefillsThatDifferFromEqualSplitAreFlaggedForReview() {
        let (alice, bob) = (Self.alice, Self.bob)
        let history = Self.historyWhereCoffeeIsAlwaysAlices(alice: alice, bob: bob)
        let parsedReceipt = Self.parsedReceipt(items: [("咖啡", 1_000), ("面包", 600)], totalMinor: 1_600)

        let vm = SplitMatrixViewModel(
            parsedReceipt: parsedReceipt,
            payer: alice,
            people: [alice, bob],
            source: .photo,
            defaultParticipants: [alice, bob],
            history: history
        )

        XCTAssertTrue(vm.isPrefilledFromHistory(vm.items[0]))
        XCTAssertFalse(vm.isPrefilledFromHistory(vm.items[1]), "面包的预填就等于均摊，不值得占用户的注意力")
        XCTAssertEqual(vm.suggestionSummary, "已按最近几次的分法预填 1 项，请核对")

        // 用户自己动过这一行之后，"按上次"就过期了。
        vm.toggle(person: bob, for: vm.items[0])
        XCTAssertFalse(vm.isPrefilledFromHistory(vm.items[0]))
        XCTAssertNil(vm.suggestionSummary)
    }

    /// 猜错时的退路：一键推平回均摊，不用一行行点回去。
    func testApplyEqualSplitToAllItemsUndoesEveryPrefill() {
        let (alice, bob) = (Self.alice, Self.bob)
        let history = Self.historyWhereCoffeeIsAlwaysAlices(alice: alice, bob: bob)
        let parsedReceipt = Self.parsedReceipt(items: [("咖啡", 1_000), ("面包", 600)], totalMinor: 1_600)
        let vm = SplitMatrixViewModel(
            parsedReceipt: parsedReceipt,
            payer: alice,
            people: [alice, bob],
            source: .photo,
            defaultParticipants: [alice, bob],
            history: history
        )

        vm.applyEqualSplitToAllItems()

        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: alice.id), 500)
        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: bob.id), 500)
        XCTAssertNil(vm.suggestionSummary)
        XCTAssertFalse(vm.isPrefilledFromHistory(vm.items[0]))
    }

    /// 没历史就是现在这套：选中的人均摊所有项目，一个字都没变。
    func testWithoutHistoryEveryItemStillFallsBackToEqualSplit() {
        let (alice, bob) = (Self.alice, Self.bob)
        let parsedReceipt = Self.parsedReceipt(items: [("咖啡", 1_000)], totalMinor: 1_000)

        let vm = SplitMatrixViewModel(
            parsedReceipt: parsedReceipt,
            payer: alice,
            people: [alice, bob],
            source: .photo,
            defaultParticipants: [alice, bob]
        )

        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: alice.id), 500)
        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: bob.id), 500)
        XCTAssertNil(vm.suggestionSummary)
    }

    private static let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: true, createdAt: Date(timeIntervalSince1970: 1))
    private static let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))

    /// 两周的历史：咖啡都是 Alice 一个人的，面包都是两人分。
    private static func historyWhereCoffeeIsAlwaysAlices(alice: Person, bob: Person) -> SplitHistory {
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        var shares: [ItemShare] = []
        for weeksAgo in 1...2 {
            let receiptId = UUID()
            let date = Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(-Double(weeksAgo) * 7 * 86_400)
            receipts.append(
                Receipt(
                    id: receiptId,
                    merchantName: "Market",
                    date: date,
                    currency: .usd,
                    payerPersonId: alice.id,
                    source: .photo,
                    rawTotalMinor: 1_500,
                    taxMinor: 0,
                    tipMinor: 0,
                    discountMinor: 0,
                    rawOCRLayout: nil,
                    createdAt: date,
                    updatedAt: date
                )
            )
            let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "咖啡", quantity: 1, amountMinor: 900, sourceLineReference: nil)
            let bread = ReceiptItem(id: UUID(), receiptId: receiptId, name: "面包", quantity: 1, amountMinor: 600, sourceLineReference: nil)
            items.append(contentsOf: [coffee, bread])
            shares.append(contentsOf: SplitAllocator.equalSplit(itemId: coffee.id, amountMinor: 900, people: [alice]))
            shares.append(contentsOf: SplitAllocator.equalSplit(itemId: bread.id, amountMinor: 600, people: [alice, bob]))
        }
        return SplitHistory(receipts: receipts, items: items, shares: shares)
    }

    private static func parsedReceipt(items: [(String, Int)], totalMinor: Int) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: "Market",
            dateISO8601: "2026-07-20",
            currency: .usd,
            items: items.map { ParsedReceiptItem(name: $0.0, quantity: 1, amountMinor: $0.1, sourceLine: $0.0) },
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: totalMinor,
            unassignedAmountLines: []
        )
    }

    /// 编辑已入账的账单、在校对页删掉中间某一项之后，剩下的项目必须还挂在原来的
    /// 承担人头上。这里曾经按数组下标把新项目和旧项目配对：删掉第一项后面的项整体
    /// 前移，每一行认领上一项的 id 和承担人，钱被静默记到了别人头上。
    func testDeletingAnItemWhileEditingKeepsRemainingItemsWithTheirOwners() {
        let (receipt, items, shares, people) = Self.editableThreeItemReceipt()
        let (payer, alice, bob) = (people[0], people[1], people[2])
        let (cake, bread) = (items[1], items[2])

        // 走一遍真实路径：详情页「编辑账单」→ 校对页减号删掉「咖啡」→ 改总额 → 继续分账。
        let review = ReceiptReviewViewModel(receipt: receipt, items: items)
        review.removeItem(at: 0)
        review.updateTotalAmount(text: "26.00")

        let vm = SplitMatrixViewModel(
            parsedReceipt: review.parsedReceipt,
            payer: payer,
            people: people,
            source: .manual,
            existingReceipt: receipt,
            existingItems: items,
            existingShares: shares,
            itemRowIdentifiers: review.itemRowIdentifiers
        )

        XCTAssertEqual(vm.items.map(\.id), [cake.id, bread.id], "剩下的项目要保住自己的身份，不能顺位认领前一项的 id")
        XCTAssertEqual(vm.items.map(\.name), ["蛋糕", "面包"])
        XCTAssertNil(vm.shareAmount(itemId: cake.id, personId: alice.id), "蛋糕本来就跟 Alice 无关")
        XCTAssertEqual(vm.shareAmount(itemId: cake.id, personId: bob.id), 2_000)
        XCTAssertEqual(vm.shareAmount(itemId: bread.id, personId: alice.id), 300)
        XCTAssertEqual(vm.shareAmount(itemId: bread.id, personId: bob.id), 300)
        XCTAssertEqual(vm.totalShareAmount(for: alice.id), 300)
        XCTAssertEqual(vm.totalShareAmount(for: bob.id), 2_300)
    }

    /// 编辑时新加的一行是全新的项目，不该继承任何人的分账——宁可让保存按钮拦住
    /// （"每个项目至少选择一个承担人"），也不能替用户猜一个承担人。这里先删一项
    /// 再补一行，行数回到 3：按下标配对时新行会顶着「面包」的身份，连人带钱一起
    /// 继承过来。
    func testItemAddedAfterADeletionDoesNotInheritAnyonesSplit() {
        let (receipt, items, shares, people) = Self.editableThreeItemReceipt()
        let (payer, alice, bob) = (people[0], people[1], people[2])
        let (cake, bread) = (items[1], items[2])

        let review = ReceiptReviewViewModel(receipt: receipt, items: items)
        review.removeItem(at: 0)
        review.addItem()
        review.updateItemAmount(at: 2, text: "4.00")
        review.updateTotalAmount(text: "30.00")

        let vm = SplitMatrixViewModel(
            parsedReceipt: review.parsedReceipt,
            payer: payer,
            people: people,
            source: .manual,
            existingReceipt: receipt,
            existingItems: items,
            existingShares: shares,
            itemRowIdentifiers: review.itemRowIdentifiers
        )

        let addedItem = vm.items[2]
        XCTAssertEqual(Array(vm.items.map(\.id).prefix(2)), [cake.id, bread.id], "留下来的两项身份不变")
        XCTAssertFalse(items.map(\.id).contains(addedItem.id), "新增行拿到的是新 id")
        XCTAssertNil(vm.shareAmount(itemId: addedItem.id, personId: alice.id))
        XCTAssertNil(vm.shareAmount(itemId: addedItem.id, personId: bob.id))
        XCTAssertNil(vm.shareAmount(itemId: addedItem.id, personId: payer.id))
        XCTAssertEqual(vm.shareAmount(itemId: bread.id, personId: alice.id), 300)
        XCTAssertEqual(vm.shareAmount(itemId: bread.id, personId: bob.id), 300)
    }

    /// 咖啡 $10（Alice 独担）、蛋糕 $20（Bob 独担）、面包 $6（两人各 $3），合计 $36。
    /// 返回的 people 依次是 付款人 / Alice / Bob。
    private static func editableThreeItemReceipt() -> (Receipt, [ReceiptItem], [ItemShare], [Person]) {
        let receiptId = UUID()
        let payer = Person(id: UUID(), name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let receipt = Receipt(
            id: receiptId,
            merchantName: "Cafe",
            date: Date(timeIntervalSince1970: 100),
            currency: .usd,
            payerPersonId: payer.id,
            source: .manual,
            rawTotalMinor: 3_600,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            rawOCRLayout: nil,
            createdAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let coffee = ReceiptItem(id: UUID(), receiptId: receiptId, name: "咖啡", quantity: 1, amountMinor: 1_000, sourceLineReference: nil)
        let cake = ReceiptItem(id: UUID(), receiptId: receiptId, name: "蛋糕", quantity: 1, amountMinor: 2_000, sourceLineReference: nil)
        let bread = ReceiptItem(id: UUID(), receiptId: receiptId, name: "面包", quantity: 1, amountMinor: 600, sourceLineReference: nil)
        let shares = [
            ItemShare(id: UUID(), receiptItemId: coffee.id, personId: alice.id, amountMinor: 1_000, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: cake.id, personId: bob.id, amountMinor: 2_000, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: bread.id, personId: alice.id, amountMinor: 300, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: bread.id, personId: bob.id, amountMinor: 300, isManualOverride: false)
        ]
        return (receipt, [coffee, cake, bread], shares, [payer, alice, bob])
    }

    func testParsedReceiptInitializerWithDefaultParticipantsSplitsOnlyAmongThem() {
        let payer = Person(id: UUID(), name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#5C96B1", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#B98A5C", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        let parsedReceipt = ParsedReceipt(
            merchantName: "早市",
            dateISO8601: "2026-06-07",
            currency: .rmb,
            items: [ParsedReceiptItem(name: "包子", quantity: 1, amountMinor: 750, sourceLine: "包子 7.50")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 750,
            unassignedAmountLines: []
        )

        let vm = SplitMatrixViewModel(
            parsedReceipt: parsedReceipt,
            payer: payer,
            people: [payer, alice, bob],
            source: .manual,
            defaultParticipants: [payer]
        )

        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: payer.id), 750)
        XCTAssertNil(vm.shareAmount(itemId: vm.items[0].id, personId: alice.id))
        XCTAssertNil(vm.shareAmount(itemId: vm.items[0].id, personId: bob.id))
        XCTAssertEqual(vm.activePeople.map(\.id), [payer.id])

        vm.toggleParticipant(alice)

        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: payer.id), 375)
        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: alice.id), 375)
    }

    func testParsedReceiptInitializerWithEmptyDefaultParticipantsFallsBackToEveryone() {
        let payer = Person(id: UUID(), name: "我", themeColorHex: "#5B7F75", isSelf: true, createdAt: Date(timeIntervalSince1970: 0))
        let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#5C96B1", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
        let parsedReceipt = ParsedReceipt(
            merchantName: "早市",
            dateISO8601: "2026-06-07",
            currency: .rmb,
            items: [ParsedReceiptItem(name: "包子", quantity: 1, amountMinor: 750, sourceLine: "包子 7.50")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 750,
            unassignedAmountLines: []
        )

        let vm = SplitMatrixViewModel(
            parsedReceipt: parsedReceipt,
            payer: payer,
            people: [payer, alice],
            source: .manual,
            defaultParticipants: []
        )

        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: payer.id), 375)
        XCTAssertEqual(vm.shareAmount(itemId: vm.items[0].id, personId: alice.id), 375)
    }

    /// 手填过的分账金额是用户明确指定的钱。重新编辑一次账单（哪怕只改了商家名）
    /// 不能把它静默推平回均摊——那是把钱记到别人头上。
    func testEditingAReceiptKeepsManuallyEnteredShareAmounts() {
        let (receipt, items, shares, people) = Self.editableThreeItemReceipt()
        let (payer, alice, bob) = (people[0], people[1], people[2])
        let bread = items[2]

        // 面包 $6.00 原本 Alice/Bob 各 $3.00，用户把 Alice 手改成 $1.00
        var manualShares = shares
        manualShares.removeAll { $0.receiptItemId == bread.id }
        manualShares.append(ItemShare(id: UUID(), receiptItemId: bread.id, personId: alice.id, amountMinor: 100, isManualOverride: true))
        manualShares.append(ItemShare(id: UUID(), receiptItemId: bread.id, personId: bob.id, amountMinor: 500, isManualOverride: false))

        // 详情页「编辑账单」→ 只改商家名 → 继续分账
        let review = ReceiptReviewViewModel(receipt: receipt, items: items)
        review.parsedReceipt.merchantName = "改了个名字"

        let vm = SplitMatrixViewModel(
            parsedReceipt: review.parsedReceipt,
            payer: payer,
            people: people,
            source: .manual,
            existingReceipt: receipt,
            existingItems: items,
            existingShares: manualShares,
            itemRowIdentifiers: review.itemRowIdentifiers
        )

        XCTAssertEqual(vm.shareAmount(itemId: bread.id, personId: alice.id), 100, "手填的份额必须原样保住")
        XCTAssertEqual(vm.shareAmount(itemId: bread.id, personId: bob.id), 500, "剩下的才按新价重分")
    }
}


@MainActor
final class SplitGridGeometryTests: XCTestCase {
    private let widths: [CGFloat] = [44, 175.5, 176, 230, 264, 319, 337]

    func testEmptyGridHasNoTargets() {
        for width in widths {
            let frame = CGRect(x: 17, y: 31, width: width, height: 55)
            XCTAssertNil(SplitGrid.index(at: CGPoint(x: frame.midX, y: frame.midY), in: frame, count: 0))
        }
    }

    func testMemberCellsAndUnusedSlots() {
        for width in widths {
            for count in [1, 2, 3, 4, 5, 10, 11] {
                let columns = SplitGrid.columns(width: width, count: count)
                let context = "width \(width), count \(count), columns \(columns)"
                guard (1...count).contains(columns) else {
                    XCTFail(context)
                    continue
                }
                let cellWidth = width / CGFloat(columns)
                XCTAssertGreaterThanOrEqual(cellWidth, 44, context)
                if count <= 4 && width >= CGFloat(count) * 44 {
                    XCTAssertEqual(columns, count, context)
                }

                let rows = (count + columns - 1) / columns
                let frame = CGRect(x: 17.5, y: 31.5, width: width, height: CGFloat(rows) * 57 + 9)
                let cellHeight = frame.height / CGFloat(rows)
                for slot in 0..<(rows * columns) {
                    let x = frame.minX + CGFloat(slot % columns) * cellWidth
                    let y = frame.minY + CGFloat(slot / columns) * cellHeight
                    let expected: Int? = slot < count ? slot : nil
                    for point in [
                        CGPoint(x: x + cellWidth / 2, y: y + cellHeight / 2),
                        CGPoint(x: x + 0.5, y: y + 0.5),
                        CGPoint(x: x + cellWidth - 0.5, y: y + cellHeight - 0.5)
                    ] {
                        XCTAssertEqual(SplitGrid.index(at: point, in: frame, count: count),
                                       expected, "\(context), slot \(slot), point \(point)")
                    }
                }

                let firstX = frame.minX + cellWidth / 2
                let firstY = frame.minY + cellHeight / 2
                for point in [
                    CGPoint(x: frame.minX - 0.5, y: firstY),
                    CGPoint(x: frame.maxX + 0.5, y: firstY),
                    CGPoint(x: firstX, y: frame.minY - 0.5),
                    CGPoint(x: firstX, y: frame.maxY + 0.5)
                ] {
                    XCTAssertNil(SplitGrid.index(at: point, in: frame, count: count),
                                 "\(context), outside \(point)")
                }
            }
        }
    }
}
