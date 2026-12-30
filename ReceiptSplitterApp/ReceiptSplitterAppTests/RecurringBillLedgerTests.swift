import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

final class RecurringBillLedgerTests: XCTestCase {
    private var pacificCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        var components = DateComponents()
        components.calendar = pacificCalendar
        components.timeZone = pacificCalendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return pacificCalendar.date(from: components)!
    }

    private func person(id: String, name: String, isSelf: Bool = false) -> Person {
        Person(
            id: UUID(uuidString: id)!,
            name: name,
            themeColorHex: "#5B7F75",
            isSelf: isSelf,
            createdAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func bill(
        id: String = "00000000-0000-0000-0000-0000000000AA",
        displayName: String = "房租",
        payerPersonId: UUID,
        amountMinor: Int?,
        startDate: Date,
        schedule: RecurringSchedule = .monthly(every: 1, anchorDay: 15),
        endDate: Date? = nil,
        isPaused: Bool = false,
        lastGeneratedOccurrence: Date? = nil,
        category: ReceiptCategory? = .home
    ) -> RecurringBill {
        RecurringBill(
            id: UUID(uuidString: id)!,
            displayName: displayName,
            currency: .usd,
            payerPersonId: payerPersonId,
            category: category,
            amountMinor: amountMinor,
            schedule: schedule,
            startDate: startDate,
            endDate: endDate,
            isPaused: isPaused,
            lastGeneratedOccurrence: lastGeneratedOccurrence,
            note: nil,
            createdAt: startDate
        )
    }

    private func makeLedger(store: CountingLedgerStateStore? = nil) -> LedgerViewModel {
        let me = person(id: "00000000-0000-0000-0000-000000000001", name: "我", isSelf: true)
        return LedgerViewModel(
            selfPerson: me,
            people: [],
            initialBalances: [:],
            storage: store
        )
    }

    func testLegacySnapshotWithoutRecurringBillsDecodesAsEmptyArray() throws {
        let me = person(id: "00000000-0000-0000-0000-000000000001", name: "我", isSelf: true)
        let legacy = LedgerSnapshot(
            selfPerson: me,
            people: [],
            balanceBasis: [:],
            settlements: [],
            receipts: [],
            receiptItems: [],
            itemShares: []
        )
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as! [String: Any]
        XCTAssertNotNil(object.removeValue(forKey: "recurringBills"), "编码后应有 recurringBills 键，本测试再把它剥掉模拟旧账本")
        object.removeValue(forKey: "pendingRecurringAmountEntries")
        XCTAssertNil(object["recurringBills"])

        let decoded = try JSONDecoder().decode(
            LedgerSnapshot.self,
            from: try JSONSerialization.data(withJSONObject: object)
        )
        XCTAssertTrue(decoded.recurringBills.isEmpty)
        XCTAssertTrue(decoded.pendingRecurringAmountEntries.isEmpty)
    }

    func testMaterializeReusesSplitMatrixConstructionAndAssignsOnlySelf() throws {
        let me = person(id: "00000000-0000-0000-0000-000000000001", name: "我", isSelf: true)
        let alice = person(id: "00000000-0000-0000-0000-000000000002", name: "Alice")
        let occurrence = date(2025, 3, 15)
        let template = bill(
            payerPersonId: me.id,
            amountMinor: 185_000,
            startDate: occurrence
        )

        let parsed = RecurringBillMaterializer.makeParsedReceipt(
            bill: template,
            occurrence: occurrence,
            amountMinor: 185_000,
            calendar: pacificCalendar
        )
        let viaMatrix = SplitMatrixViewModel(
            parsedReceipt: parsed,
            payer: me,
            people: [me, alice],
            source: .recurring,
            defaultParticipants: [me]
        )
        let viaMaterializer = RecurringBillMaterializer.materialize(
            bill: template,
            occurrence: occurrence,
            amountMinor: 185_000,
            selfPerson: me,
            people: [alice],
            calendar: pacificCalendar
        )

        let matrixReceipt = try XCTUnwrap(viaMatrix.receipt)
        XCTAssertEqual(viaMaterializer.receipt.source, .recurring)
        XCTAssertEqual(viaMaterializer.receipt.source, matrixReceipt.source)
        XCTAssertEqual(viaMaterializer.receipt.merchantName, "房租")
        XCTAssertEqual(viaMaterializer.receipt.merchantName, matrixReceipt.merchantName)
        XCTAssertEqual(viaMaterializer.receipt.currency, .usd)
        XCTAssertEqual(viaMaterializer.receipt.payerPersonId, me.id)
        XCTAssertEqual(viaMaterializer.receipt.category, .home)
        XCTAssertEqual(viaMaterializer.receipt.rawTotalMinor, 185_000)
        XCTAssertEqual(viaMaterializer.receipt.taxMinor, 0)
        XCTAssertEqual(viaMaterializer.receipt.tipMinor, 0)
        XCTAssertEqual(viaMaterializer.receipt.discountMinor, 0)
        XCTAssertEqual(viaMaterializer.receipt.date, occurrence, "日期必须是 scheduler 给出的 occurrence，不能被 yyyy-MM-dd 解析成 UTC 午夜")

        XCTAssertEqual(viaMaterializer.items.map(\.name), ["房租"])
        XCTAssertEqual(viaMaterializer.items.map(\.name), viaMatrix.items.map(\.name))
        XCTAssertEqual(viaMaterializer.items.map(\.amountMinor), [185_000])
        XCTAssertEqual(viaMaterializer.items.map(\.amountMinor), viaMatrix.items.map(\.amountMinor))
        XCTAssertEqual(viaMaterializer.shares.map(\.personId), [me.id])
        XCTAssertEqual(Set(viaMaterializer.shares.map(\.personId)), Set(viaMatrix.shares.map(\.personId)))
        XCTAssertEqual(viaMaterializer.shares.map(\.amountMinor), [185_000])
        XCTAssertFalse(viaMaterializer.shares.contains { $0.personId == alice.id }, "默认仅自己，Alice 不应进分账")
    }

    func testGenerateFixedBillsMaterializesReceiptsAndWatermarkInTheSameSave() throws {
        let store = CountingLedgerStateStore()
        let vm = makeLedger(store: store)
        let start = date(2025, 1, 15)
        vm.upsertRecurringBill(bill(
            payerPersonId: vm.selfPerson.id,
            amountMinor: 185_000,
            startDate: start
        ))
        let savesAfterUpsert = store.saveCount

        let created = vm.generateDueRecurringBills(now: date(2025, 3, 15), calendar: pacificCalendar)

        XCTAssertEqual(created, 3)
        XCTAssertEqual(store.saveCount, savesAfterUpsert + 1, "账单和水位线必须同一次落盘")
        let snapshot = try XCTUnwrap(store.savedSnapshot)
        XCTAssertEqual(snapshot.receipts.count, 3)
        XCTAssertEqual(snapshot.receiptItems.count, 3)
        XCTAssertEqual(Set(snapshot.receipts.map(\.source)), [.recurring])
        XCTAssertEqual(snapshot.receipts.map(\.rawTotalMinor), [185_000, 185_000, 185_000])
        XCTAssertEqual(
            snapshot.recurringBills.first?.lastGeneratedOccurrence,
            RecurringBillScheduler.occurrences(
                of: bill(payerPersonId: vm.selfPerson.id, amountMinor: 185_000, startDate: start),
                upTo: date(2025, 3, 15),
                calendar: pacificCalendar
            ).last
        )
        XCTAssertEqual(vm.receipts.count, snapshot.receipts.count)
        XCTAssertEqual(vm.recurringBills.first?.lastGeneratedOccurrence, snapshot.recurringBills.first?.lastGeneratedOccurrence)
    }

    func testGenerateIsIdempotentAfterWatermarkAdvances() {
        let vm = makeLedger()
        vm.upsertRecurringBill(bill(
            payerPersonId: vm.selfPerson.id,
            amountMinor: 2_000,
            startDate: date(2025, 1, 15)
        ))

        XCTAssertEqual(vm.generateDueRecurringBills(now: date(2025, 2, 15), calendar: pacificCalendar), 2)
        XCTAssertEqual(vm.generateDueRecurringBills(now: date(2025, 2, 15), calendar: pacificCalendar), 0)
        XCTAssertEqual(vm.receipts.count, 2)
    }

    func testGenerateFloatingCreatesPendingEntriesWithoutInventingAnAmount() throws {
        let store = CountingLedgerStateStore()
        let vm = makeLedger(store: store)
        let start = date(2025, 1, 15)
        let priorItem = ReceiptItem(
            id: UUID(),
            receiptId: UUID(),
            name: "水电",
            quantity: 1,
            amountMinor: 8_500,
            sourceLineReference: nil
        )
        vm.recordReceipt(
            Receipt(
                id: priorItem.receiptId,
                merchantName: "水电",
                date: date(2024, 12, 15),
                currency: .usd,
                payerPersonId: vm.selfPerson.id,
                source: .manual,
                rawTotalMinor: 8_500,
                taxMinor: 0,
                tipMinor: 0,
                discountMinor: 0,
                rawOCRLayout: nil,
                createdAt: date(2024, 12, 15),
                updatedAt: date(2024, 12, 15),
                category: .home
            ),
            items: [priorItem],
            shares: [
                ItemShare(
                    id: UUID(),
                    receiptItemId: priorItem.id,
                    personId: vm.selfPerson.id,
                    amountMinor: 8_500,
                    isManualOverride: false
                )
            ]
        )
        vm.upsertRecurringBill(bill(
            displayName: "水电",
            payerPersonId: vm.selfPerson.id,
            amountMinor: nil,
            startDate: start
        ))
        let savesBeforeGenerate = store.saveCount

        let created = vm.generateDueRecurringBills(now: date(2025, 2, 15), calendar: pacificCalendar)

        XCTAssertEqual(created, 2)
        XCTAssertEqual(store.saveCount, savesBeforeGenerate + 1)
        let snapshot = try XCTUnwrap(store.savedSnapshot)
        XCTAssertEqual(snapshot.receipts.filter { $0.source == .recurring }.count, 0, "浮动账单不得入账")
        XCTAssertEqual(snapshot.pendingRecurringAmountEntries.count, 2)
        XCTAssertEqual(snapshot.recurringBills.first?.lastGeneratedOccurrence, snapshot.pendingRecurringAmountEntries.last?.occurrence)
        XCTAssertNil(snapshot.recurringBills.first?.amountMinor)
        XCTAssertFalse(
            snapshot.receipts.contains { $0.source == .recurring && $0.rawTotalMinor == 8_500 },
            "绝不能拿上一期 85.00 填进浮动账单"
        )
    }

    func testFillPendingAmountUsesTheSameMaterializerAndDoesNotReusePriorAmount() throws {
        let vm = makeLedger()
        vm.upsertRecurringBill(bill(
            displayName: "水电",
            payerPersonId: vm.selfPerson.id,
            amountMinor: nil,
            startDate: date(2025, 1, 15)
        ))
        _ = vm.generateDueRecurringBills(now: date(2025, 1, 15), calendar: pacificCalendar)
        let entry = try XCTUnwrap(vm.pendingRecurringAmountEntries.first)

        XCTAssertTrue(vm.fillPendingRecurringAmount(entryId: entry.id, amountMinor: 4_321))
        XCTAssertTrue(vm.pendingRecurringAmountEntries.isEmpty)
        let receipt = try XCTUnwrap(vm.receipts.first)
        XCTAssertEqual(receipt.source, .recurring)
        XCTAssertEqual(receipt.rawTotalMinor, 4_321, "金额必须是用户刚填的，不是上一期或模板里的空值")
        XCTAssertEqual(receipt.merchantName, "水电")
        XCTAssertEqual(vm.receiptItems.map(\.amountMinor), [4_321])
        XCTAssertEqual(vm.itemShares.map(\.personId), [vm.selfPerson.id])
        XCTAssertFalse(vm.fillPendingRecurringAmount(entryId: entry.id, amountMinor: 4_321))
        XCTAssertFalse(vm.fillPendingRecurringAmount(entryId: UUID(), amountMinor: 100))
        XCTAssertFalse(vm.fillPendingRecurringAmount(entryId: entry.id, amountMinor: 0))
    }

    func testPausedBillIsNotGeneratedAndDeleteRemovesPendingEntries() {
        let vm = makeLedger()
        let paused = bill(
            payerPersonId: vm.selfPerson.id,
            amountMinor: 1_000,
            startDate: date(2025, 1, 15),
            isPaused: true
        )
        vm.upsertRecurringBill(paused)
        XCTAssertEqual(vm.generateDueRecurringBills(now: date(2025, 6, 15), calendar: pacificCalendar), 0)
        XCTAssertTrue(vm.receipts.isEmpty)

        vm.upsertRecurringBill(bill(
            id: "00000000-0000-0000-0000-0000000000BB",
            displayName: "DoorDash",
            payerPersonId: vm.selfPerson.id,
            amountMinor: nil,
            startDate: date(2025, 1, 15)
        ))
        _ = vm.generateDueRecurringBills(now: date(2025, 2, 15), calendar: pacificCalendar)
        XCTAssertEqual(vm.pendingRecurringAmountEntries.count, 2)

        XCTAssertTrue(vm.deleteRecurringBill(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000BB")!))
        XCTAssertTrue(vm.pendingRecurringAmountEntries.isEmpty)
        XCTAssertEqual(vm.recurringBills.count, 1)
    }

    func testUnconsumedOccurrencesDoNotAdvanceWatermark() {
        let vm = makeLedger()
        vm.upsertRecurringBill(bill(
            payerPersonId: vm.selfPerson.id,
            amountMinor: 0,
            startDate: date(2025, 1, 15)
        ))

        XCTAssertEqual(vm.generateDueRecurringBills(now: date(2025, 3, 15), calendar: pacificCalendar), 0)
        XCTAssertTrue(vm.receipts.isEmpty)
        XCTAssertTrue(vm.pendingRecurringAmountEntries.isEmpty)
        XCTAssertNil(
            vm.recurringBills.first?.lastGeneratedOccurrence,
            "没被消费的 occurrence 不能推进水位线，否则这三期会永久消失"
        )

        var fixed = vm.recurringBills[0]
        fixed.amountMinor = 1_000
        vm.upsertRecurringBill(fixed)
        XCTAssertEqual(vm.generateDueRecurringBills(now: date(2025, 3, 15), calendar: pacificCalendar), 3)
        XCTAssertEqual(vm.receipts.count, 3)
    }

    func testUpsertUpdatesExistingBillWithoutDuplicating() {
        let vm = makeLedger()
        var template = bill(
            payerPersonId: vm.selfPerson.id,
            amountMinor: 100,
            startDate: date(2030, 1, 15)
        )
        vm.upsertRecurringBill(template)
        template.displayName = "改过的房租"
        template.amountMinor = nil
        vm.upsertRecurringBill(template)

        XCTAssertEqual(vm.recurringBills.count, 1)
        XCTAssertEqual(vm.recurringBills.first?.displayName, "改过的房租")
        XCTAssertNil(vm.recurringBills.first?.amountMinor)
    }
}

final class CountingLedgerStateStore: LedgerStateStoring {
    var savedSnapshot: LedgerSnapshot?
    private(set) var saveCount = 0

    /// The store refuses to begin an empty book unless it knows that it is new.
    func fishCanStartEmpty() -> Bool { savedSnapshot == nil }

    func loadSnapshot() -> LedgerSnapshot? {
        savedSnapshot
    }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
        savedSnapshot = snapshot
        saveCount += 1
    }
}
