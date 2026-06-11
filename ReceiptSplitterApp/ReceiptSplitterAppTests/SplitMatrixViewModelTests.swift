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
            ]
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
}
