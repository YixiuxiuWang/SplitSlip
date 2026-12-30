import CryptoKit
import Foundation
import ReceiptSplitterCore
import SwiftData
import XCTest
@testable import ReceiptSplitterApp

/// A process boundary is simulated by discarding the store, view model and queue.
/// No transport, launch arguments, defaults suite, or shared application directory.
final class FishLedgerQueueTests: XCTestCase {
    private struct Example {
        let date = Date(timeIntervalSinceReferenceDate: 812_034_567.125)
        let me = Person(id: UUID(), name: "我", themeColorHex: "#114411", isSelf: true, createdAt: .distantPast)
        let friend = Person(id: UUID(), name: "小青", themeColorHex: "#334411", isSelf: false, createdAt: .distantFuture)
        let id = UUID()
        let itemID = UUID()
        let splitID = UUID()
        let revision = 7

        var receipt: Receipt {
            Receipt(id: id, merchantName: "试算杂货", date: date, currency: .rmb, payerPersonId: me.id,
                    source: .manual, rawTotalMinor: 301, taxMinor: 0, tipMinor: 0, discountMinor: 0,
                    rawOCRLayout: OCRLayout(lines: []), createdAt: date, updatedAt: date, category: .groceries,
                    rawTextLines: ["假票识别原文"], desktopRevision: revision)
        }

        var item: ReceiptItem {
            ReceiptItem(id: itemID, receiptId: id, name: "豆子", quantity: 1, amountMinor: 301,
                        sourceLineReference: "假票行原文", taxMinor: 3, crvMinor: 1, weight: PackSize(value: 125, unit: .g))
        }

        var share: ItemShare {
            ItemShare(id: splitID, receiptItemId: itemID, personId: friend.id, amountMinor: 301, isManualOverride: true)
        }

        var seed: LedgerSnapshot {
            LedgerSnapshot(selfPerson: me, people: [friend], balanceBasis: [friend.id: .init(usd: -43, rmb: 900)],
                           settlements: [], receipts: [], receiptItems: [], itemShares: [])
        }

        var saved: LedgerSnapshot {
            var book = seed
            book.receipts = [receipt]
            book.receiptItems = [item]
            book.itemShares = [share]
            return book
        }

        var full: LedgerSnapshot {
            var book = saved
            let bill = RecurringBill(id: UUID(), displayName: "试算水费", currency: .usd, payerPersonId: me.id,
                                     category: .home, amountMinor: nil, schedule: .monthly(every: 1, anchorDay: 12),
                                     startDate: date, endDate: nil, isPaused: false, lastGeneratedOccurrence: date,
                                     note: "按月填", createdAt: date)
            book.recurringBills = [bill]
            book.pendingRecurringAmountEntries = [.init(id: UUID(), billId: bill.id, occurrence: date)]
            book.pantryProfiles = [.init(strictKey: "beans-125", looseKey: "beans", displayName: "豆子",
                                         unitGrams: 125, nutrition: .init(proteinGramsPer100g: 21), updatedAt: date)]
            book.pantryStockRecords = [.init(receiptItemId: itemID, finishedAt: date, wastedFraction: 0.25, updatedAt: date)]
            book.settlements = [.init(id: UUID(), fromPersonId: friend.id, toPersonId: me.id, currency: .rmb,
                                      amountMinor: 27, date: date, note: "留二角七分", createdAt: date)]
            return book
        }

        @MainActor func start(_ q: FishLedgerQueue) throws {
            try q.begin(id: id, revision: revision, receipt: receipt, items: [item], shares: [share])
        }

        @MainActor func save(_ ledger: LedgerViewModel) throws -> LedgerSnapshot {
            try ledger.commitFish(receipt: receipt, items: [item], shares: [share])
        }
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func store(_ root: URL) throws -> SwiftDataLedgerStateStore {
        let config = ModelConfiguration(url: root.appendingPathComponent("fixture.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: LedgerSnapshotRecord.self, configurations: config)
        return SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
    }

    @MainActor
    func testRestartBetweenCommitAndRecoveryBindsAckToExactlyThatBook() async throws {
        let root = try temporaryDirectory()
        let example = Example()
        do {
            let storage = try store(root)
            storage.saveSnapshot(example.seed)
            storage.flush()
            let ledger = LedgerViewModel(storage: storage)
            let queue = try FishLedgerQueue(directory: root, pairingID: "a")
            try queue.enqueue(ledger.durableFishSnapshot(), force: false)
            try example.start(queue)
            let saved = try example.save(ledger)
            XCTAssertEqual(saved.receipts, [example.receipt])
            XCTAssertEqual(saved.balanceBasis, example.seed.balanceBasis)
        }

        let ledger = LedgerViewModel(storage: try store(root))
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        let saved = try ledger.durableFishSnapshot()
        XCTAssertEqual(saved.balanceBasis, example.seed.balanceBasis)
        try queue.recover(saved)
        try queue.recover(saved)
        let first = try XCTUnwrap(queue.next)
        XCTAssertEqual(first.order, 1)
        XCTAssertTrue(try LedgerBackup.decodeSnapshot(from: first.body).receipts.isEmpty)
        try queue.complete(first)
        let book = try XCTUnwrap(queue.next)
        XCTAssertEqual(book.order, 2)
        XCTAssertEqual(book.path, "/v1/ledger")
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: book.body).receipts.map(\.id), [example.id])
        XCTAssertThrowsError(try queue.complete(first))
        try queue.complete(book)

        let reopened = try FishLedgerQueue(directory: root, pairingID: "a")
        let ack = try XCTUnwrap(reopened.next)
        XCTAssertEqual(ack.path, "/v1/receipts/\(example.id.uuidString.lowercased())/ack")
        XCTAssertTrue(ack.drafts)
        XCTAssertNil(ack.order)
        XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: ack.body),
                       ["revision": example.revision, "ledgerOrder": 2])
        try reopened.complete(ack)
        try reopened.enqueue(saved, force: false)
        XCTAssertNil(reopened.next)
        XCTAssertTrue(reopened.contains(example.id))
        XCTAssertThrowsError(try example.start(reopened))
    }

    @MainActor
    func testInterruptedBeforeSaveCanRetryButCannotAcknowledgeOrDeclineWhileUnresolved() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        try e.start(queue)
        XCTAssertFalse(queue.contains(e.id))
        XCTAssertThrowsError(try queue.enqueue(e.seed, force: true))
        XCTAssertThrowsError(try queue.decline(id: e.id, revision: e.revision))
        let recovered = try FishLedgerQueue(directory: root, pairingID: "a")
        XCTAssertThrowsError(try recovered.recover(e.seed)) { error in
            XCTAssertEqual(error as? FishDraftIssue, .notPersisted)
        }
        XCTAssertNil(recovered.next)
        XCTAssertFalse(recovered.contains(e.id))
        try recovered.recover(e.seed)
        try e.start(recovered)
        try recovered.recover(e.saved)
        XCTAssertEqual(recovered.next?.order, 1)
    }

    @MainActor
    func testMismatchNeverProducesBookOrAck() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        for index in 0..<8 {
            let queue = try FishLedgerQueue(directory: root, pairingID: "changed-\(index)")
            try e.start(queue)
            var changed = e.saved
            switch index {
            case 0: changed.receipts[0].desktopRevision = 8
            case 1: changed.receipts[0].date.addTimeInterval(86_400)
            case 2: changed.receipts[0].payerPersonId = e.friend.id
            case 3: changed.itemShares[0].amountMinor -= 1
            case 4: changed.receiptItems[0].name = "换了商品"
            case 5: changed.receipts[0].merchantName = "另一家"
            case 6: changed.receipts[0].rawTotalMinor += 1
            default: changed.itemShares[0].personId = e.me.id
            }
            XCTAssertThrowsError(try queue.recover(changed))
            XCTAssertThrowsError(try queue.enqueue(changed, force: true))
            XCTAssertNil(queue.next)
            XCTAssertThrowsError(try queue.decline(id: e.id, revision: e.revision))
        }
    }

    @MainActor
    func testEditDeleteAndForcedRetryKeepOriginalBytesUntilCompleted() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let storage = try store(root)
        storage.saveSnapshot(e.seed)
        storage.flush()
        let ledger = LedgerViewModel(storage: storage)
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        var notifications = 0
        ledger.onFishChange = { notifications += 1 }
        try e.start(queue)
        let saved = try e.save(ledger)
        XCTAssertEqual(notifications, 0)
        try queue.recover(saved)
        let original = try XCTUnwrap(queue.next)
        var edit = e.receipt
        edit.merchantName = "修订"
        XCTAssertTrue(ledger.updateReceipt(edit, items: [e.item], shares: [e.share]))
        let edited = try ledger.durableFishSnapshot()
        try queue.enqueue(edited, force: false)
        try queue.enqueue(edited, force: true)
        XCTAssertTrue(ledger.deleteReceipt(id: e.id))
        XCTAssertEqual(notifications, 2)
        let deletion = try ledger.durableFishSnapshot()
        try queue.enqueue(deletion, force: false)

        let reopened = try FishLedgerQueue(directory: root, pairingID: "a")
        try reopened.recover(deletion)
        try reopened.enqueue(deletion, force: true)
        XCTAssertEqual(reopened.next, original)
        try reopened.complete(original)
        let ack = try XCTUnwrap(reopened.next)
        XCTAssertTrue(ack.path.hasSuffix("/ack"))
        XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: ack.body)["ledgerOrder"], 1)
        try reopened.complete(ack)
        let second = try XCTUnwrap(reopened.next)
        XCTAssertEqual(second.order, 2)
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: second.body).receipts.first?.merchantName, "修订")
        try reopened.complete(second)
        let third = try XCTUnwrap(reopened.next)
        XCTAssertEqual(third.order, 3)
        XCTAssertTrue(try LedgerBackup.decodeSnapshot(from: third.body).receipts.isEmpty)
        try reopened.complete(third)
        XCTAssertNil(reopened.next)
        XCTAssertTrue(reopened.contains(e.id))
        XCTAssertThrowsError(try e.start(reopened))
        try reopened.enqueue(deletion, force: true)
        XCTAssertEqual(reopened.next?.order, 4)
    }

    @MainActor
    func testDeletionBeforeRecoveryIsNotMistakenForAnUnwrittenIntent() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        do {
            let storage = try store(root)
            storage.saveSnapshot(e.seed)
            storage.flush()
            let ledger = LedgerViewModel(storage: storage)
            try e.start(FishLedgerQueue(directory: root, pairingID: "a"))
            _ = try e.save(ledger)
            XCTAssertTrue(ledger.deleteReceipt(id: e.id))
            ledger.flushPendingSave()
        }
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        let ledger = LedgerViewModel(storage: try store(root))
        let book = try ledger.durableFishSnapshot()
        try queue.recover(book)
        XCTAssertTrue(queue.contains(e.id))
        XCTAssertNil(queue.next)
        XCTAssertThrowsError(try e.start(queue))
        XCTAssertThrowsError(try e.save(ledger))
        XCTAssertThrowsError(try queue.decline(id: e.id, revision: e.revision))
    }

    @MainActor
    func testPairingIsolationDeclineAndStaleWriter() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let a = try FishLedgerQueue(directory: root, pairingID: "one")
        let stale = try FishLedgerQueue(directory: root, pairingID: "one")
        try a.decline(id: e.id, revision: e.revision)
        XCTAssertThrowsError(try stale.enqueue(e.seed, force: true))
        let packet = try XCTUnwrap(a.next)
        XCTAssertEqual(packet.path, "/v1/receipts/\(e.id.uuidString.lowercased())/decline")
        XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: packet.body), ["revision": e.revision])
        let b = try FishLedgerQueue(directory: root, pairingID: "two")
        XCTAssertNil(b.next)
        XCTAssertFalse(b.contains(e.id))
        try b.enqueue(e.seed, force: false)
        XCTAssertEqual(b.next?.order, 1)
        XCTAssertThrowsError(try b.complete(packet))
        let reopened = try FishLedgerQueue(directory: root, pairingID: "one")
        XCTAssertEqual(reopened.next, packet)
        try reopened.complete(packet)
        let settled = try FishLedgerQueue(directory: root, pairingID: "one")
        XCTAssertNil(settled.next)
        XCTAssertTrue(settled.contains(e.id))
        XCTAssertThrowsError(try e.start(settled))
        XCTAssertThrowsError(try settled.decline(id: e.id, revision: e.revision))
    }

    @MainActor
    func testBadQueueStopsAndFailedReplacementDoesNotConsumePacket() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let directory = root.appendingPathComponent("queue")
        let queue = try FishLedgerQueue(directory: directory, pairingID: "a")
        try queue.enqueue(e.saved, force: false)
        let packet = try XCTUnwrap(queue.next)
        let moved = root.appendingPathComponent("moved")
        let manager = FileManager.default
        try manager.moveItem(at: directory, to: moved)
        try Data("occupied".utf8).write(to: directory)
        // next is deliberately nonthrowing. drain's final recover must
        // distinguish this read error from a successfully emptied queue.
        XCTAssertNil(queue.next)
        XCTAssertThrowsError(try queue.recover(e.saved))
        XCTAssertThrowsError(try queue.complete(packet))
        try manager.removeItem(at: directory)
        try manager.moveItem(at: moved, to: directory)
        XCTAssertEqual(try FishLedgerQueue(directory: directory, pairingID: "a").next, packet)
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let file = try XCTUnwrap(files.first)
        var bytes = try Data(contentsOf: file)
        bytes[bytes.count / 2] ^= 1
        try bytes.write(to: file, options: .atomic)
        XCTAssertThrowsError(try FishLedgerQueue(directory: directory, pairingID: "a"))
        XCTAssertNil(queue.next)
        XCTAssertThrowsError(try queue.recover(e.saved))
        XCTAssertThrowsError(try queue.enqueue(e.seed, force: true))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    // Use the same raw snapshot in both paths. Core also defaults malformed sources.
    private func pantryData(_ book: LedgerSnapshot, source: Any?) throws -> (stored: Data, backup: Data) {
        let data = try LedgerBackup.makeBackupData(from: book)
        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var snapshot = try XCTUnwrap(envelope["snapshot"] as? [String: Any])
        var profiles = try XCTUnwrap(snapshot["pantryProfiles"] as? [[String: Any]])
        profiles[0]["source"] = source
        snapshot["pantryProfiles"] = profiles
        envelope["snapshot"] = snapshot
        return (try JSONSerialization.data(withJSONObject: snapshot), try JSONSerialization.data(withJSONObject: envelope))
    }

    @MainActor
    func testLegacyPantrySourceSurvivesDiskBackupAndQueue() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        var book = e.full
        book.pantryProfiles.append(.init(strictKey: "rice-50", looseKey: "rice", displayName: "米",
                                         source: .estimated, updatedAt: e.date))
        let legacy = try pantryData(book, source: nil)
        let core = try JSONDecoder().decode(LedgerSnapshot.self, from: legacy.stored)
        XCTAssertEqual(core.pantryProfiles.map(\.source), [.manual, .estimated])
        XCTAssertEqual(try LedgerSnapshot.decodeStored(legacy.stored), core)
        let imported = try LedgerBackup.decodeSnapshot(from: legacy.backup)
        XCTAssertEqual(imported, core)
        let exported = try LedgerBackup.makeBackupData(from: imported)
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let snapshot = try XCTUnwrap(envelope["snapshot"] as? [String: Any])
        let profiles = try XCTUnwrap(snapshot["pantryProfiles"] as? [[String: Any]])
        XCTAssertEqual(profiles.compactMap { $0["source"] as? String }, ["manual", "estimated"])
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: exported), core)

        let file = root.appendingPathComponent("ledger")
        try legacy.stored.write(to: file)
        let ledger = LedgerViewModel(storage: DiskLedger(file))
        let saved = try ledger.durableFishSnapshot()
        XCTAssertEqual(saved.pantryProfiles, core.pantryProfiles)
        XCTAssertEqual(try Data(contentsOf: file), legacy.stored)
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        try queue.enqueue(saved, force: false)
        let packet = try XCTUnwrap(queue.next)
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: packet.body).pantryProfiles, core.pantryProfiles)
        let storage = DiskLedger(file)
        storage.saveSnapshot(imported)
        XCTAssertEqual(storage.persistedFishSnapshot(), core)
    }

    @MainActor
    func testExplicitInvalidPantrySourceAndModernOmissionStayInvalid() async throws {
        let book = Example().full
        for value in ["unknown", 1, false, NSNull()] as [Any] {
            let bad = try pantryData(book, source: value)
            XCTAssertThrowsError(try LedgerSnapshot.decodeStored(bad.stored))
            XCTAssertThrowsError(try LedgerBackup.decodeSnapshot(from: bad.backup))
        }
        let legacy = try pantryData(book, source: nil)
        var modern = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy.stored) as? [String: Any])
        modern["retiredFishIDs"] = [String]()
        XCTAssertThrowsError(try LedgerSnapshot.decodeStored(JSONSerialization.data(withJSONObject: modern)))
    }

    @MainActor
    func testRecurringPayerCannotBeDeletedUntilLastBillIsRemoved() async throws {
        let e = Example()
        var book = e.seed
        book.balanceBasis = [:]
        var bill = e.full.recurringBills[0]
        bill.payerPersonId = e.friend.id
        bill.amountMinor = 123_456
        bill.isPaused = true
        book.recurringBills = [e.full.recurringBills[0], bill]
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(book)
        let ledger = LedgerViewModel(storage: storage)
        XCTAssertFalse(ledger.canDeletePerson(id: e.friend.id))
        XCTAssertFalse(ledger.deletePerson(id: e.friend.id))
        XCTAssertEqual(storage.persistedFishSnapshot(), book)
        XCTAssertTrue(ledger.deleteRecurringBill(id: bill.id))
        XCTAssertTrue(ledger.deletePerson(id: e.friend.id))
    }

    @MainActor
    func testOrphanRecurringPayerCannotBeExportedOrQueued() async throws {
        let e = Example()
        var book = e.seed
        book.recurringBills = e.full.recurringBills
        book.recurringBills[0].payerPersonId = e.friend.id
        XCTAssertNoThrow(try LedgerBackup.fishSnapshot(book))
        XCTAssertNoThrow(try LedgerBackup.makeBackupData(from: book))
        book.people = []
        book.balanceBasis = [:]
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(book))
        XCTAssertThrowsError(try LedgerBackup.makeBackupData(from: book))
        let queue = try FishLedgerQueue(directory: temporaryDirectory(), pairingID: "a")
        XCTAssertThrowsError(try queue.enqueue(book, force: false))
        XCTAssertNil(queue.next)
    }

    @MainActor
    func testStaleRecurringEditorCannotReplaceOrInsertAfterPayerRemoval() async throws {
        let e = Example()
        var book = e.seed
        book.balanceBasis = [:]
        let full = e.full
        book.recurringBills = full.recurringBills
        book.pendingRecurringAmountEntries = full.pendingRecurringAmountEntries
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(book)
        let ledger = LedgerViewModel(storage: storage)
        var edit = book.recurringBills[0]
        edit.payerPersonId = e.friend.id
        var addition = e.full.recurringBills[0]
        addition.payerPersonId = e.friend.id
        addition.isPaused = true
        XCTAssertTrue(ledger.deletePerson(id: e.friend.id))
        let before = ledger.currentSnapshot
        let writes = storage.writes
        XCTAssertFalse(ledger.upsertRecurringBill(edit))
        XCTAssertFalse(ledger.upsertRecurringBill(addition))
        XCTAssertEqual(ledger.currentSnapshot, before)
        XCTAssertEqual(storage.writes, writes)
        XCTAssertEqual(storage.persistedFishSnapshot(), before)
    }

    @MainActor
    func testOrphanRecurringBillsWaitForPayerRepairWithoutConsumingPendingAmounts() async throws {
        let e = Example()
        var book = e.full
        let missing = UUID()
        book.recurringBills[0].payerPersonId = missing
        var fixed = e.full.recurringBills[0]
        fixed.payerPersonId = missing
        fixed.amountMinor = 12_345
        book.recurringBills.append(fixed)
        let pending = book.pendingRecurringAmountEntries[0]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let due = try XCTUnwrap(calendar.date(byAdding: .month, value: 1, to: e.date))
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(book)
        let ledger = LedgerViewModel(storage: storage)
        let before = ledger.currentSnapshot
        let writes = storage.writes
        XCTAssertEqual(ledger.generateDueRecurringBills(now: due, calendar: calendar), 0)
        XCTAssertFalse(ledger.fillPendingRecurringAmount(entryId: pending.id, amountMinor: 321))
        XCTAssertEqual(ledger.currentSnapshot, before)
        XCTAssertEqual(storage.writes, writes)
        XCTAssertEqual(storage.persistedFishSnapshot(), book)

        fixed.payerPersonId = e.friend.id
        XCTAssertTrue(ledger.upsertRecurringBill(fixed))
        XCTAssertEqual(ledger.generateDueRecurringBills(now: due, calendar: calendar), 1)
        XCTAssertEqual(ledger.receipts.map(\.payerPersonId), [e.me.id, e.friend.id])
        XCTAssertEqual(ledger.recurringBills[0], book.recurringBills[0])
        XCTAssertEqual(ledger.pendingRecurringAmountEntries, book.pendingRecurringAmountEntries)
        var floating = book.recurringBills[0]
        floating.payerPersonId = e.me.id
        XCTAssertTrue(ledger.upsertRecurringBill(floating))
        XCTAssertTrue(ledger.fillPendingRecurringAmount(entryId: pending.id, amountMinor: 321))
        XCTAssertEqual(ledger.receipts.map(\.payerPersonId), [e.me.id, e.friend.id, e.me.id])
        XCTAssertTrue(ledger.pendingRecurringAmountEntries.isEmpty)
        XCTAssertEqual(storage.persistedFishSnapshot(), ledger.currentSnapshot)
    }

    @MainActor
    func testFullV1RoundTripRetainsDetailsAndLocalDayWithoutOCR() async throws {
        let root = try temporaryDirectory()
        let book = Example().full
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        try queue.enqueue(book, force: false)
        let packet = try XCTUnwrap(queue.next)
        let backup = try JSONDecoder().decode(LedgerBackupEnvelope.self, from: packet.body)
        XCTAssertEqual(backup.format, LedgerBackupEnvelope.currentFormat)
        XCTAssertEqual(backup.version, 1)
        let exported = try LedgerBackup.decodeSnapshot(from: packet.body)
        var expected = book
        expected.receipts[0].rawTextLines = nil
        expected.receipts[0].rawOCRLayout = nil
        expected.receiptItems[0].sourceLineReference = nil
        expected.receipts[0].date = exported.receipts[0].date
        expected.settlements[0].date = exported.settlements[0].date
        XCTAssertEqual(exported, expected)
        XCTAssertFalse(String(decoding: packet.body, as: UTF8.self).contains("原文"))
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: LedgerBackup.makeBackupData(from: book)), book)
        XCTAssertNotNil(book.receipts[0].rawOCRLayout)
        for offset in [-11, 14] {
            var local = Calendar(identifier: .gregorian)
            local.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: offset * 3600))
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
            let shifted = try LedgerBackup.fishSnapshot(book, zone: local.timeZone)
            let parts: Set<Calendar.Component> = [.year, .month, .day]
            let shown = utc.dateComponents(parts, from: book.receipts[0].date)
            XCTAssertEqual(utc.dateComponents(parts, from: shifted.receipts[0].date), shown)
            XCTAssertEqual(utc.dateComponents(parts, from: shifted.settlements[0].date), shown)
            XCTAssertEqual(local.dateComponents(parts, from: shifted.receipts[0].date), shown)
            XCTAssertEqual(local.dateComponents(parts, from: shifted.settlements[0].date), shown)
        }
    }

    func testHistoricalBookKeepsUTCDisplayDaysAcrossZones() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let parts: Set<Calendar.Component> = [.year, .month, .day]
        let october = Date(timeIntervalSinceReferenceDate: 812_505_600) // Oct 1 2026 00:00 UTC
        let december = Date(timeIntervalSinceReferenceDate: 820_454_399.875) // Dec 31 2026 23:59:59.875 UTC
        var book = Example().full
        book.receipts[0].desktopRevision = nil
        book.receipts[0].date = october
        book.settlements[0].date = december
        let original = book
        let west = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let east = try XCTUnwrap(TimeZone(secondsFromGMT: 14 * 3600))
        let minusTwelve = try XCTUnwrap(TimeZone(secondsFromGMT: -12 * 3600))
        XCTAssertEqual(utc.dateComponents(in: west, from: october).month, 9)
        XCTAssertEqual(utc.dateComponents(in: east, from: december).year, 2027)
        var previous = original
        for zone in [west, east, west, minusTwelve, utc.timeZone] {
            var local = utc
            local.timeZone = zone
            for input in [original, previous] {
                let sent = try LedgerBackup.fishSnapshot(input, zone: zone)
                for (displayed, before, after) in [
                    (october, input.receipts[0].date, sent.receipts[0].date),
                    (december, input.settlements[0].date, sent.settlements[0].date)
                ] {
                    let day = utc.dateComponents(parts, from: displayed)
                    XCTAssertEqual(utc.dateComponents(parts, from: after), day)
                    XCTAssertEqual(local.dateComponents(parts, from: after), day)
                    if local.dateComponents(parts, from: before) == day {
                        XCTAssertEqual(after, before)
                    } else {
                        XCTAssertNotEqual(after, before)
                    }
                }
                previous = sent
            }
        }
        XCTAssertEqual(book, original)
    }

    @MainActor
    func testHistoricalQueueRetainsDaysAmountsAndStoppedPacket() async throws {
        let root = try temporaryDirectory()
        var book = Example().full
        book.receipts[0].date = Date(timeIntervalSinceReferenceDate: 820_454_399.875)
        book.settlements[0].date = Date(timeIntervalSinceReferenceDate: 812_505_600)
        let queue = try FishLedgerQueue(directory: root, pairingID: "days")
        try queue.enqueue(book, force: false)
        let head = try XCTUnwrap(queue.next)
        let sent = try LedgerBackup.decodeSnapshot(from: head.body)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        XCTAssertTrue(utc.isDate(sent.receipts[0].date, inSameDayAs: book.receipts[0].date))
        XCTAssertTrue(utc.isDate(sent.settlements[0].date, inSameDayAs: book.settlements[0].date))
        XCTAssertEqual(sent.receipts[0].rawTotalMinor, 301)
        XCTAssertEqual(sent.settlements[0].amountMinor, 27)
        XCTAssertNil(queue.stopped)
        try queue.stop(head, because: .older)
        let reopened = try FishLedgerQueue(directory: root, pairingID: "days")
        try reopened.enqueue(book, force: false)
        var invalid = book
        invalid.itemShares[0].amountMinor = 302
        XCTAssertThrowsError(try reopened.enqueue(invalid, force: false))
        XCTAssertEqual(reopened.next, head)
        XCTAssertEqual(reopened.stopped, .older)
        XCTAssertNil(try reopened.reviewableOrder())
    }

    @MainActor
    func testZoneChangeCannotReviseStoppedBookEvenAfterUndo() async throws {
        let root = try temporaryDirectory()
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let west = try XCTUnwrap(TimeZone(secondsFromGMT: -7 * 3600))
        var a = Example().full
        a.receipts[0].desktopRevision = nil
        a.receipts[0].date = Date(timeIntervalSinceReferenceDate: 812_505_600)
        a.settlements[0].date = a.receipts[0].date.addingTimeInterval(60)
        let shifted = try LedgerBackup.fishSnapshot(a, zone: west)
        XCTAssertNotEqual(shifted.receipts[0].date, a.receipts[0].date)
        XCTAssertNotEqual(shifted.settlements[0].date, a.settlements[0].date)

        let q = try FishLedgerQueue(directory: root, pairingID: "hold")
        try q.enqueue(a, force: false, zone: utc)
        let head = try XCTUnwrap(q.next)
        try q.stop(head, because: .declined)
        let reopened = try FishLedgerQueue(directory: root, pairingID: "hold")
        try reopened.enqueue(a, force: true, zone: west)
        XCTAssertNil(try reopened.reviewableOrder())
        var b = a
        b.receipts[0].date = a.receipts[0].date.addingTimeInterval(86_400)
        try reopened.enqueue(b, force: false, zone: west)
        XCTAssertEqual(try reopened.reviewableOrder(), 2)
        try reopened.enqueue(a, force: false, zone: west)
        XCTAssertNil(try reopened.reviewableOrder())
        XCTAssertThrowsError(try reopened.resume(reviewing: 2))
        XCTAssertThrowsError(try reopened.resume(reviewing: 3))
        XCTAssertEqual(reopened.next, head)
        XCTAssertEqual(reopened.stopped, .declined)
        XCTAssertTrue(reopened.reviewed.isEmpty)
    }

    @MainActor
    func testRestoredBookAcrossZonesWaitsBehindPendingReplacement() async throws {
        let root = try temporaryDirectory()
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let west = try XCTUnwrap(TimeZone(secondsFromGMT: -7 * 3600))
        var a = Example().full
        a.receipts[0].date = Date(timeIntervalSinceReferenceDate: 812_505_600)
        a.settlements[0].date = a.receipts[0].date.addingTimeInterval(60)
        let q = try FishLedgerQueue(directory: root, pairingID: "undo")
        try q.enqueue(a, force: false, zone: utc)
        let head = try XCTUnwrap(q.next)
        try q.stop(head, because: .older)
        var b = a
        b.settlements[0].date = a.settlements[0].date.addingTimeInterval(86_400)
        try q.enqueue(b, force: false, zone: utc)
        XCTAssertEqual(try q.reviewableOrder(), 2)
        try q.resume(reviewing: 2)
        let pending = try XCTUnwrap(q.next)
        let history = q.reviewed
        XCTAssertEqual(history.first?.packets, [head])
        // A 202 leaves B pending. A later undo must wait its turn.
        try q.enqueue(b, force: true, zone: west)
        try q.enqueue(a, force: false, zone: west)
        let reopened = try FishLedgerQueue(directory: root, pairingID: "undo")
        XCTAssertEqual(reopened.next, pending)
        XCTAssertFalse(try reopened.isRestored(pending))
        XCTAssertNil(reopened.stopped)
        try reopened.complete(pending)
        let restored = try XCTUnwrap(reopened.next)
        XCTAssertEqual(restored.order, 3)
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: restored.body),
                       try LedgerBackup.fishSnapshot(a, zone: west))
        XCTAssertTrue(try reopened.isRestored(restored))
        try reopened.stop(restored, because: .restored)
        var edit = a
        edit.receiptItems[0].name = "换了商品"
        try reopened.enqueue(edit, force: false, zone: utc)
        let finalQueue = try FishLedgerQueue(directory: root, pairingID: "undo")
        XCTAssertEqual(try finalQueue.reviewableOrder(), 4)
        XCTAssertEqual(finalQueue.stopped, .restored)
        XCTAssertEqual(finalQueue.next, restored)
        XCTAssertEqual(finalQueue.reviewed, history)
    }


    @MainActor
    func testLegacyReviewUsesStoppedPacketAndKeepsPendingOrderAcrossZones() async throws {
        let root = try temporaryDirectory()
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let west = try XCTUnwrap(TimeZone(secondsFromGMT: -7 * 3600))
        var a = Example().full
        a.receipts[0].date = Date(timeIntervalSinceReferenceDate: 812_505_600)
        var b = a
        b.receiptItems[0].name = "别的商品"
        let q = try FishLedgerQueue(directory: root, pairingID: "legacy")
        try q.enqueue(a, force: false, zone: utc)
        try q.stop(XCTUnwrap(q.next), because: .declined)
        try q.enqueue(b, force: false, zone: utc)
        try q.resume(reviewing: 2)
        let pending = try XCTUnwrap(q.next)

        // Stand in for opaque pre-change digests. Preserve the actual packet evidence.
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let file = try XCTUnwrap(files.first)
        let payload = try Data(contentsOf: file).dropFirst(SHA256.Digest.byteCount)
        let object = try PropertyListSerialization.propertyList(from: Data(payload), format: nil)
        var state = try XCTUnwrap(object as? [String: Any])
        var records = try XCTUnwrap(state["reviewed"] as? [[String: Any]])
        let oldA = Data(repeating: 1, count: 32)
        let oldB = Data(repeating: 2, count: 32)
        records[0]["stoppedContent"] = oldA
        records[0]["replacementContent"] = oldB
        state["reviewed"] = records
        state["lastContent"] = oldB
        let legacy = try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
        let bytes = Data(SHA256.hash(data: legacy)) + legacy
        try bytes.write(to: file, options: .atomic)

        let reopened = try FishLedgerQueue(directory: root, pairingID: "legacy")
        try reopened.enqueue(b, force: false, zone: west)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(reopened.next, pending)
        try reopened.complete(pending)
        try reopened.enqueue(a, force: false, zone: west)
        let restored = try XCTUnwrap(reopened.next)
        XCTAssertEqual(restored.order, 3)
        XCTAssertTrue(try reopened.isRestored(restored))
        XCTAssertEqual(reopened.reviewed.first?.stoppedContent, oldA)
        XCTAssertEqual(reopened.reviewed.first?.replacementContent, oldB)
    }

    @MainActor
    func testAccountingReferencesCustomTipAndFixedBillSurviveWithoutLocalHistory() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        var book = e.full
        book.retiredFishIDs = [UUID()]
        book.receipts[0].taxMinor = 12
        book.receipts[0].tipMinor = 4
        book.receipts[0].discountMinor = 2
        book.receipts[0].rawTotalMinor = 315
        book.receipts[0].customTip = CustomTip(amountMinor: 4, basisPoints: 125, base: .postTax)
        book.receiptItems.append(ReceiptItem(id: UUID(), receiptId: e.id, name: "税费", quantity: 1,
                                             amountMinor: 12, sourceLineReference: "taxMinor"))
        book.recurringBills.append(RecurringBill(
            id: UUID(), displayName: "试算租金", currency: .rmb, payerPersonId: e.friend.id, category: .home,
            amountMinor: 123_456, schedule: .monthly(every: 2, anchorDay: 1), startDate: e.date,
            endDate: nil, isPaused: true, lastGeneratedOccurrence: nil, note: "隔月", createdAt: e.date
        ))
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        try queue.enqueue(book, force: false)
        let bytes = try XCTUnwrap(queue.next?.body)
        let restored = try LedgerBackup.decodeSnapshot(from: bytes)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("retiredFishIDs"))
        XCTAssertEqual(restored.receiptItems.last, book.receiptItems.last)
        XCTAssertEqual(restored.receipts[0].customTip, book.receipts[0].customTip)
        XCTAssertEqual(restored.receipts[0].rawTotalMinor, 315)
        XCTAssertEqual(restored.recurringBills, book.recurringBills)
        XCTAssertEqual(restored.pendingRecurringAmountEntries, book.pendingRecurringAmountEntries)
    }

    @MainActor
    func testCentsAndStableOrderWhenReopening() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        var book = e.saved
        book.balanceBasis[e.me.id] = .init(usd: 9_007_199_254_740_991, rmb: 0)
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        try queue.enqueue(book, force: false)
        let packet = try XCTUnwrap(queue.next)
        XCTAssertTrue(String(decoding: packet.body, as: UTF8.self).contains("9007199254740991"))
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: packet.body).balanceBasis, book.balanceBasis)
        let restart = try FishLedgerQueue(directory: root, pairingID: "a")
        book.balanceBasis = Dictionary(uniqueKeysWithValues: book.balanceBasis.reversed().map { ($0.key, $0.value) })
        try restart.enqueue(book, force: true)
        XCTAssertEqual(restart.next, packet)
        try restart.complete(packet)
        XCTAssertNil(restart.next)
        book.balanceBasis[e.me.id] = .init(usd: 9_007_199_254_740_992, rmb: 0)
        XCTAssertThrowsError(try restart.enqueue(book, force: false))
        XCTAssertNil(restart.next)
    }

    @MainActor
    func testUnreadableOrPartialPrimaryIsNotAnEmptyLedger() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let file = root.appendingPathComponent("ledger")
        let encoded = try JSONEncoder().encode(e.full)
        for key in ["pantryProfiles", "pantryStockRecords", "recurringBills", "pendingRecurringAmountEntries",
                    "invalidWeight", "invalidCategory", "unknownField", "missingCollection", "booleanFee"] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            if key == "missingCollection" {
                object.removeValue(forKey: "pendingRecurringAmountEntries")
            } else if key == "booleanFee" {
                var rows = try XCTUnwrap(object["receiptItems"] as? [[String: Any]])
                rows[0]["taxMinor"] = false
                object["receiptItems"] = rows
            } else if key == "invalidWeight" || key == "invalidCategory" {
                let rows = key == "invalidWeight" ? "receiptItems" : "receipts"
                var values = try XCTUnwrap(object[rows] as? [[String: Any]])
                values[0][key == "invalidWeight" ? "weight" : "category"] = "unsupported"
                object[rows] = values
            } else {
                object[key] = "unsupported"
            }
            let damaged = try JSONSerialization.data(withJSONObject: object)
            try damaged.write(to: file, options: .atomic)
            let ledger = LedgerViewModel(storage: DiskLedger(file))
            XCTAssertThrowsError(try ledger.durableFishSnapshot())
            XCTAssertEqual(ledger.readOnlyReason, .unavailable)
            XCTAssertNil(ledger.addPerson(name: "不覆盖原件"))
            ledger.replaceLedger(with: e.seed)
            XCTAssertTrue(ledger.people.isEmpty)
            XCTAssertThrowsError(try ledger.durableFishSnapshot())
            XCTAssertEqual(try Data(contentsOf: file), damaged)
        }
    }

    @MainActor
    func testPrimaryDamageCannotPromoteLegacyPreviewToSyncedData() async throws {
        let root = try temporaryDirectory()
        let configuration = ModelConfiguration(url: root.appendingPathComponent("broken.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: LedgerSnapshotRecord.self, configurations: configuration)
        let context = ModelContext(container)
        let damaged = Data("truncated".utf8)
        let key = "fixture"
        context.insert(LedgerSnapshotRecord(key: key, data: damaged))
        try context.save()
        let legacy = DiskLedger(root.appendingPathComponent("legacy"))
        let e = Example()
        legacy.saveSnapshot(e.seed)
        let storage = SwiftDataLedgerStateStore(key: key, modelContext: context, migratingFrom: legacy)
        let ledger = LedgerViewModel(storage: storage)
        XCTAssertEqual(ledger.people, e.seed.people)
        XCTAssertEqual(ledger.readOnlyReason, .preview)
        XCTAssertThrowsError(try ledger.durableFishSnapshot())
        var changes = 0
        ledger.onFishChange = { changes += 1 }
        XCTAssertNil(ledger.addPerson(name: "不许覆盖"))
        XCTAssertEqual(ledger.currentSnapshot, e.seed)
        ledger.flushPendingSave()
        XCTAssertEqual(changes, 0)
        XCTAssertThrowsError(try ledger.durableFishSnapshot())
        let check = ModelContext(container)
        let rows = try check.fetch(FetchDescriptor<LedgerSnapshotRecord>())
        XCTAssertEqual(rows.first(where: { $0.key == key })?.data, damaged)
        let restart = SwiftDataLedgerStateStore(key: key, modelContext: check, migratingFrom: nil)
        XCTAssertEqual(restart.loadSnapshot(), e.seed)
        XCTAssertNil(restart.persistedFishSnapshot())
    }

    @MainActor
    func testPreviewRejectsLocalEditsBatchesImportStockAndRecurringWork() async throws {
        let root = try temporaryDirectory()
        let storage = DiskLedger(root.appendingPathComponent("ledger"))
        let e = Example()
        let spare = Example()
        var preview = e.full
        preview.people.append(spare.friend)
        storage.preview = preview
        let ledger = LedgerViewModel(storage: storage)
        let before = ledger.currentSnapshot
        XCTAssertEqual(ledger.readOnlyReason, .preview)
        XCTAssertEqual(ledger.receipts, [e.receipt])
        var changes = 0
        ledger.onFishChange = { changes += 1 }

        XCTAssertNil(ledger.addPerson(name: "新成员"))
        XCTAssertFalse(ledger.updatePerson(id: e.friend.id, name: "改名", themeColorHex: "#123456"))
        XCTAssertFalse(ledger.canDeletePerson(id: spare.friend.id))
        XCTAssertFalse(ledger.deletePerson(id: spare.friend.id))
        XCTAssertNil(ledger.recordSettlement(person: e.friend, currency: .usd, amountMinor: 10))
        XCTAssertFalse(ledger.deleteSettlement(id: try XCTUnwrap(preview.settlements.first).id))
        XCTAssertEqual(ledger.settleAllBalances(), 0)
        var edit = e.receipt
        edit.merchantName = "改店名"
        XCTAssertFalse(ledger.updateReceipt(edit, items: [e.item], shares: [e.share]))
        XCTAssertFalse(ledger.deleteReceipt(id: e.id))
        var newReceipt = spare.receipt
        newReceipt.payerPersonId = e.me.id
        ledger.recordReceipt(newReceipt, items: [spare.item], shares: [spare.share])
        XCTAssertEqual(ledger.currentSnapshot, before)

        let profile = PantryProfile(strictKey: "试算", looseKey: "试算", displayName: "试算", source: .manual)
        XCTAssertEqual(ledger.applyEstimatedProfiles([profile]), 0)
        ledger.upsertPantryProfile(profile)
        ledger.deletePantryProfile(strictKey: "beans-125")
        ledger.setPerishabilityOverride(looseKey: "beans", displayName: "豆子", isPerishable: false)
        ledger.clearPantryStockRecord(receiptItemId: e.itemID)
        ledger.upsertPantryStockRecord(.init(receiptItemId: e.itemID, finishedAt: e.date, wastedFraction: 0))
        XCTAssertEqual(ledger.confirmAllPresumedFinished(), 0)
        let pending = try XCTUnwrap(preview.pendingRecurringAmountEntries.first)
        XCTAssertFalse(ledger.fillPendingRecurringAmount(entryId: pending.id, amountMinor: 200))
        XCTAssertEqual(ledger.generateDueRecurringBills(now: e.date.addingTimeInterval(70 * 86_400)), 0)
        XCTAssertFalse(ledger.deleteRecurringBill(id: pending.billId))
        ledger.upsertRecurringBill(try XCTUnwrap(e.full.recurringBills.first))
        XCTAssertEqual(ledger.currentSnapshot, before)
        ledger.people.removeAll()
        XCTAssertEqual(ledger.currentSnapshot, before)
        ledger.replaceLedger(with: e.seed)
        ledger.flushPendingSave()
        XCTAssertEqual(ledger.currentSnapshot, before)
        XCTAssertThrowsError(try ledger.durableFishSnapshot())
        XCTAssertThrowsError(try spare.save(ledger))
        XCTAssertTrue(ledger.persistedDesktopRevisions().isEmpty)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(storage.writes, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.file.path))
    }

    @MainActor
    func testFirstReadbackLostAfterCommitFreezesOldBookAndPreservesIntent() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let storage = DiskLedger(root.appendingPathComponent("ledger"))
        storage.saveSnapshot(e.seed)
        let ledger = LedgerViewModel(storage: storage)
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        try e.start(queue)
        storage.loseReadAfterNextWrite = true
        XCTAssertThrowsError(try e.save(ledger))
        let saved = try XCTUnwrap(storage.persistedFishSnapshot())
        XCTAssertEqual(saved.receipts, [e.receipt])
        XCTAssertEqual(ledger.readOnlyReason, .unverifiedWrite)
        XCTAssertEqual(ledger.currentSnapshot, e.seed)
        XCTAssertNil(ledger.addPerson(name: "不能覆盖刚写的票"))
        XCTAssertEqual(ledger.settleAllBalances(), 0)
        ledger.replaceLedger(with: e.seed)
        ledger.flushPendingSave()
        XCTAssertThrowsError(try ledger.durableFishSnapshot())
        XCTAssertTrue(ledger.persistedDesktopRevisions().isEmpty)
        XCTAssertEqual(storage.writes, 2)
        XCTAssertEqual(storage.persistedFishSnapshot(), saved)
        XCTAssertNil(queue.next)

        let reopened = LedgerViewModel(storage: DiskLedger(storage.file))
        let pending = try FishLedgerQueue(directory: root, pairingID: "a")
        XCTAssertThrowsError(try e.start(pending))
        XCTAssertNil(pending.next)
        try pending.recover(reopened.durableFishSnapshot())
        let book = try XCTUnwrap(pending.next)
        XCTAssertEqual(book.path, "/v1/ledger")
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: book.body).receipts.map(\.id), [e.id])
        try pending.complete(book)
        let ack = try XCTUnwrap(pending.next)
        XCTAssertEqual(ack.path, "/v1/receipts/\(e.id.uuidString.lowercased())/ack")
        XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: ack.body),
                       ["revision": e.revision, "ledgerOrder": 1])
        try pending.complete(ack)
        XCTAssertTrue(reopened.deleteReceipt(id: e.id))
        try pending.recover(reopened.durableFishSnapshot())
        XCTAssertThrowsError(try e.start(pending))
        XCTAssertThrowsError(try e.save(reopened))
        reopened.recordReceipt(e.receipt, items: [e.item], shares: [e.share])
        XCTAssertTrue(try reopened.durableFishSnapshot().receipts.isEmpty)
        XCTAssertNil(pending.next)
    }

    @MainActor
    func testLocalWriteFailureRollsBackAndCannotReportSuccess() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let storage = DiskLedger(root.appendingPathComponent("ledger"))
        storage.saveSnapshot(e.seed)
        let ledger = LedgerViewModel(storage: storage)
        storage.destination = root
        var changes = 0
        ledger.onFishChange = { changes += 1 }
        XCTAssertNil(ledger.addPerson(name: "保存失败"))
        XCTAssertEqual(ledger.readOnlyReason, .unverifiedWrite)
        XCTAssertEqual(ledger.currentSnapshot, e.seed)
        XCTAssertEqual(ledger.settleAllBalances(), 0)
        XCTAssertEqual(storage.persistedFishSnapshot(), e.seed)
        XCTAssertEqual(storage.writes, 2)
        XCTAssertEqual(changes, 0)
        storage.destination = storage.file
        XCTAssertEqual(try ledger.durableFishSnapshot(), e.seed)
        XCTAssertNotNil(ledger.addPerson(name: "核对原账后重试"))
        XCTAssertEqual(changes, 1)
    }

    @MainActor
    func testUnpairedFreshStoreAndInMemoryBookStillAcceptEdits() async throws {
        let root = try temporaryDirectory()
        let storage = try store(root)
        let ledger = LedgerViewModel(storage: storage)
        XCTAssertNil(ledger.readOnlyReason)
        XCTAssertTrue(try ledger.durableFishSnapshot().receipts.isEmpty)
        XCTAssertNil(storage.persistedFishSnapshot())
        let person = try XCTUnwrap(ledger.addPerson(name: "未配对"))
        ledger.flushPendingSave()
        let reopened = LedgerViewModel(storage: try store(root))
        XCTAssertEqual(try reopened.durableFishSnapshot().people, [person])
        XCTAssertTrue(reopened.deletePerson(id: person.id))
        let memory = LedgerViewModel(people: [])
        XCTAssertNotNil(memory.addPerson(name: "本地"))
        XCTAssertEqual(memory.people.count, 1)
        XCTAssertThrowsError(try memory.durableFishSnapshot())
    }

    @MainActor
    func testImportAndLegacyOpeningAreNotSubtractedTwice() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let storage = DiskLedger(root.appendingPathComponent("ledger"))
        var old = e.saved
        old.balanceBasis[e.friend.id] = .init(usd: 0, rmb: 301)
        storage.saveSnapshot(old)
        let ledger = LedgerViewModel(storage: storage)
        XCTAssertEqual(try ledger.durableFishSnapshot().balanceBasis[e.friend.id]?.rmb, 0)
        XCTAssertEqual(storage.loadSnapshot(), old)
        let file = try LedgerBackup.makeBackupData(from: e.saved)
        ledger.replaceLedger(with: try LedgerBackup.decodeSnapshot(from: file))
        let reopened = LedgerViewModel(storage: storage)
        XCTAssertEqual(try reopened.durableFishSnapshot().balanceBasis, e.seed.balanceBasis)
        var future = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? [String: Any])
        future["version"] = 2
        XCTAssertThrowsError(try LedgerBackup.decodeSnapshot(from: JSONSerialization.data(withJSONObject: future)))
    }

    @MainActor
    func testRealWriteFailureAndWrongReadbackLeaveUIAndOutboxUncommitted() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let file = root.appendingPathComponent("ledger")
        let storage = DiskLedger(file)
        storage.saveSnapshot(e.seed)
        let ledger = LedgerViewModel(storage: storage)
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        try e.start(queue)
        // DiskLedger writes to a directory on purpose, then returns a modified copy on the second attempt.
        storage.destination = root
        XCTAssertThrowsError(try e.save(ledger))
        XCTAssertTrue(ledger.receipts.isEmpty)
        XCTAssertNil(queue.next)
        storage.destination = file
        storage.changeShareOnWrite = true
        XCTAssertThrowsError(try e.save(ledger))
        XCTAssertTrue(ledger.receipts.isEmpty)
        XCTAssertThrowsError(try ledger.durableFishSnapshot())
        let restarted = try FishLedgerQueue(directory: root, pairingID: "a")
        let wrong = try XCTUnwrap(storage.persistedFishSnapshot())
        XCTAssertThrowsError(try restarted.recover(wrong))
        XCTAssertNil(restarted.next)
    }

    @MainActor
    func testStaleWritersCannotUndoTicketAfterLostReadback() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let first = DiskLedger(root.appendingPathComponent("ledger"))
        first.saveSnapshot(e.seed)
        let writer = LedgerViewModel(storage: first)
        let other = DiskLedger(first.file)
        let oldEditor = LedgerViewModel(storage: other)
        let oldManual = LedgerViewModel(storage: other)
        var changes = 0
        oldEditor.onFishChange = { changes += 1 }
        let queue = try FishLedgerQueue(directory: root, pairingID: "a")
        try e.start(queue)
        first.loseReadAfterNextWrite = true
        XCTAssertThrowsError(try e.save(writer))
        let written = try XCTUnwrap(first.persistedFishSnapshot())
        XCTAssertEqual(written.receipts, [e.receipt])

        XCTAssertThrowsError(try e.save(oldManual)) {
            if case FishDraftIssue.notPersisted = $0 { return }
            XCTFail("Expected the old book to fail verification")
        }
        XCTAssertNil(oldEditor.addPerson(name: "旧窗口"))
        XCTAssertEqual(oldEditor.readOnlyReason, .unverifiedWrite)
        XCTAssertEqual(oldEditor.currentSnapshot, e.seed)
        XCTAssertEqual(other.writes, 0)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(first.persistedFishSnapshot(), written)
        XCTAssertNil(queue.next)
        let reopened = LedgerViewModel(storage: DiskLedger(first.file))
        let pending = try FishLedgerQueue(directory: root, pairingID: "a")
        try pending.recover(reopened.durableFishSnapshot())
        let book = try XCTUnwrap(pending.next)
        XCTAssertEqual(book.path, "/v1/ledger")
        XCTAssertEqual(try LedgerBackup.decodeSnapshot(from: book.body).receipts.map(\.id), [e.id])
        try pending.complete(book)
        XCTAssertEqual(pending.next?.path, "/v1/receipts/\(e.id.uuidString.lowercased())/ack")
    }

    @MainActor
    func testSwiftDataFreshAndConsecutiveWritesRejectBothKindsOfStaleBase() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: LedgerSnapshotRecord.self, configurations: config)
        let first = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
        let other = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
        let writer = LedgerViewModel(storage: first)
        let staleEmpty = LedgerViewModel(storage: other)
        var changes = 0
        writer.onFishChange = { changes += 1 }
        XCTAssertNil(first.persistedFishSnapshot())
        let a = try XCTUnwrap(writer.addPerson(name: "甲"))
        XCTAssertNil(staleEmpty.addPerson(name: "旧空本"))
        XCTAssertEqual(other.persistedFishSnapshot()?.people, [a])
        let stale = LedgerViewModel(storage: other)
        let b = try XCTUnwrap(writer.addPerson(name: "乙"))
        XCTAssertFalse(stale.deletePerson(id: a.id))
        XCTAssertEqual(stale.people, [a])
        XCTAssertEqual(other.persistedFishSnapshot()?.people, [a, b])
        XCTAssertTrue(writer.deletePerson(id: a.id))
        XCTAssertEqual(try writer.durableFishSnapshot().people, [b])
        XCTAssertEqual(changes, 3)
    }

    @MainActor
    func testMigratedViewIsNotProofOfTheOriginalPrimary() async throws {
        let e = Example()
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        var legacy = e.saved
        legacy.balanceBasis[e.friend.id] = .init(usd: 0, rmb: 301)
        storage.saveSnapshot(legacy)
        let old = LedgerViewModel(storage: storage)
        let normalized = old.currentSnapshot
        XCTAssertNotEqual(legacy, normalized)
        storage.saveSnapshot(normalized)
        XCTAssertThrowsError(try old.durableFishSnapshot())
        // A second valid ticket rules out rejection merely because an ID was reused.
        let other = Example()
        let receipt = Receipt(id: other.id, merchantName: "第二张假票", date: other.date, currency: .rmb,
                              payerPersonId: e.me.id, source: .manual, rawTotalMinor: 301, taxMinor: 0, tipMinor: 0,
                              discountMinor: 0, rawOCRLayout: OCRLayout(lines: []), createdAt: other.date,
                              updatedAt: other.date, category: .groceries, rawTextLines: [], desktopRevision: other.revision)
        let share = ItemShare(id: other.splitID, receiptItemId: other.itemID, personId: e.friend.id,
                              amountMinor: 301, isManualOverride: true)
        XCTAssertThrowsError(try old.commitFish(receipt: receipt, items: [other.item], shares: [share])) {
            if case FishDraftIssue.notPersisted = $0 { return }
            XCTFail("Expected the changed primary to prevent a manual save")
        }
        XCTAssertNil(old.addPerson(name: "不能覆盖另一版本"))
        XCTAssertEqual(storage.writes, 2)
        XCTAssertEqual(storage.persistedFishSnapshot(), normalized)
        let reopened = LedgerViewModel(storage: storage)
        let result = try reopened.commitFish(receipt: receipt, items: [other.item], shares: [share])
        XCTAssertEqual(result.receipts.map(\.id), [e.id, other.id])
        XCTAssertEqual(storage.writes, 3)
    }

    @MainActor
    func testOnlyVerifiedChangesConfirmImportAndLocalReceipt() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let storage = DiskLedger(root.appendingPathComponent("ledger"))
        storage.saveSnapshot(e.seed)
        let ledger = LedgerViewModel(storage: storage)
        var changes = 0
        var confirmations = 0
        ledger.onFishChange = { changes += 1 }
        ledger.replaceLedger(with: e.seed) { confirmations += 1 }
        XCTAssertEqual(storage.writes, 1)
        XCTAssertNil(ledger.readOnlyReason)
        storage.destination = root
        ledger.replaceLedger(with: e.saved) { confirmations += 1 }
        XCTAssertEqual(ledger.readOnlyReason, .unverifiedWrite)
        XCTAssertEqual(try ledger.durableFishSnapshot(), e.seed)
        ledger.recordReceipt(e.receipt, items: [e.item], shares: [e.share]) { confirmations += 1 }
        XCTAssertEqual(ledger.readOnlyReason, .unverifiedWrite)
        XCTAssertEqual(try ledger.durableFishSnapshot(), e.seed)
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(confirmations, 0)

        storage.destination = storage.file
        ledger.recordReceipt(e.receipt, items: [e.item], shares: [e.share]) { confirmations += 1 }
        ledger.recordReceipt(e.receipt, items: [e.item], shares: [e.share]) { confirmations += 1 }
        XCTAssertEqual(confirmations, 1)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(storage.persistedFishSnapshot()?.receipts, [e.receipt])
        ledger.replaceLedger(with: e.seed) { confirmations += 1 }
        ledger.replaceLedger(with: e.seed) { confirmations += 1 }
        ledger.recordReceipt(e.receipt, items: [e.item], shares: [e.share]) { confirmations += 1 }
        XCTAssertEqual(confirmations, 2)
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(storage.persistedFishSnapshot()?.retiredFishIDs, [e.id])
        XCTAssertEqual(storage.writes, 5)
    }

    @MainActor
    func testImportLostReadbackAndFailedReceiptEditNeverConfirm() async throws {
        let e = Example()
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(e.seed)
        let importer = LedgerViewModel(storage: storage)
        var confirmations = 0
        importer.onFishChange = { confirmations += 1 }
        storage.loseReadAfterNextWrite = true
        importer.replaceLedger(with: e.saved) { confirmations += 1 }
        XCTAssertEqual(importer.readOnlyReason, .unverifiedWrite)
        XCTAssertEqual(importer.currentSnapshot, e.seed)
        XCTAssertEqual(storage.persistedFishSnapshot()?.receipts, [e.receipt])
        let editor = LedgerViewModel(storage: storage)
        editor.onFishChange = { confirmations += 1 }
        var edited = e.receipt
        edited.updatedAt = e.date.addingTimeInterval(10)
        storage.loseReadAfterNextWrite = true
        XCTAssertFalse(editor.updateReceipt(edited, items: [e.item], shares: [e.share]))
        XCTAssertEqual(editor.receipts, [e.receipt])
        XCTAssertEqual(storage.persistedFishSnapshot()?.receipts, [edited])
        XCTAssertEqual(confirmations, 0)
    }

    @MainActor
    func testRecurringEditorCommitsRuleAndCatchUpTogetherOrNeither() async throws {
        let e = Example()
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(e.seed)
        let ledger = LedgerViewModel(storage: storage)
        var changes = 0
        ledger.onFishChange = { changes += 1 }
        var bill = e.full.recurringBills[0]
        bill.amountMinor = 12_345
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let due = try XCTUnwrap(calendar.date(byAdding: .month, value: 1, to: e.date))
        storage.rejectBooksWithReceipts = true
        XCTAssertFalse(ledger.upsertRecurringBill(bill, generatingThrough: due, calendar: calendar))
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(storage.writes, 2)
        XCTAssertEqual(ledger.currentSnapshot, e.seed)
        XCTAssertEqual(try ledger.durableFishSnapshot(), e.seed)
        storage.rejectBooksWithReceipts = false
        XCTAssertTrue(ledger.upsertRecurringBill(bill, generatingThrough: due, calendar: calendar))
        XCTAssertEqual(storage.writes, 3)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(ledger.receipts.count, 1)
        XCTAssertEqual(ledger.recurringBills.first?.id, bill.id)
        XCTAssertEqual(storage.persistedFishSnapshot(), ledger.currentSnapshot)
        XCTAssertEqual(ledger.generateDueRecurringBills(now: due, calendar: calendar), 0)
        XCTAssertEqual(storage.writes, 3)
    }

    @MainActor
    func testLocalReceiptRejectsRemovedPayerOrShareBeforeInsertAndEdit() async throws {
        let e = Example()
        for editing in [false, true] {
            for stalePayer in [true, false] {
                var book = e.seed
                book.balanceBasis = [:]
                var ticket = e.receipt
                ticket.desktopRevision = nil
                var own = e.share
                own.personId = e.me.id
                if editing {
                    book.receipts = [ticket]
                    book.receiptItems = [e.item]
                    book.itemShares = [own]
                }

                // The draft can outlive its selection. Only the saved graph blocks deletion.
                ticket.merchantName = "改过的假票"
                var splits = [own]
                if stalePayer {
                    ticket.payerPersonId = e.friend.id
                } else {
                    splits[0].amountMinor = 1
                    splits.append(ItemShare(id: UUID(), receiptItemId: e.itemID, personId: e.friend.id,
                                            amountMinor: 300, isManualOverride: true))
                }
                let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
                storage.saveSnapshot(book)
                let ledger = LedgerViewModel(storage: storage)
                XCTAssertTrue(ledger.deletePerson(id: e.friend.id))
                let before = ledger.currentSnapshot
                let writes = storage.writes
                var confirmations = 0
                var changes = 0
                ledger.onFishChange = { changes += 1 }
                if editing {
                    XCTAssertFalse(ledger.updateReceipt(ticket, items: [e.item], shares: splits))
                } else {
                    ledger.recordReceipt(ticket, items: [e.item], shares: splits) { confirmations += 1 }
                }
                XCTAssertEqual(confirmations, 0)
                XCTAssertEqual(changes, 0)
                XCTAssertEqual(storage.writes, writes)
                XCTAssertNil(ledger.readOnlyReason)
                XCTAssertEqual(ledger.currentSnapshot, before)
                XCTAssertEqual(storage.persistedFishSnapshot(), before)
                XCTAssertEqual(try ledger.durableFishSnapshot(), before)
            }
        }
    }

    func testLocalSplitGapBlocksUntilAllCentsAssigned() throws {
        let e = Example()
        var book = e.saved
        book.receipts[0].desktopRevision = nil
        book.itemShares = []
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(book)) {
            XCTAssertEqual($0 as? LedgerBackup.SplitGap, .init(receiptIndex: 0, rowIndex: 0, missing: 301))
        }
        book.itemShares = [e.share]
        book.itemShares[0].amountMinor = 300
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(book)) {
            XCTAssertEqual($0 as? LedgerBackup.SplitGap, .init(receiptIndex: 0, rowIndex: 0, missing: 1))
        }
        book.itemShares = [e.share]
        XCTAssertEqual(try LedgerBackup.fishSnapshot(book).itemShares, [e.share])
    }

    func testLocalSplitGapNeverMasksInvalidBookOrNewReceipt() throws {
        let e = Example()
        var book = e.saved
        book.receipts[0].desktopRevision = nil
        book.itemShares[0].amountMinor = 302
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(book)) {
            XCTAssertEqual($0 as? FishDraftIssue, .invalid)
        }
        book.itemShares = []
        book.receipts[0].rawTotalMinor = 300
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(book)) {
            XCTAssertEqual($0 as? FishDraftIssue, .invalid)
        }
        book.receipts = [e.receipt]
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(book)) {
            XCTAssertEqual($0 as? FishDraftIssue, .invalid)
        }
        XCTAssertThrowsError(try LedgerBackup.checkFishReceipt(e.receipt, items: [e.item], shares: [])) {
            XCTAssertEqual($0 as? FishDraftIssue, .invalid)
        }
    }

    func testLocalSplitGapSkipsAdjustmentRowsAndLocatesLaterReceipt() throws {
        let e = Example()
        var book = e.saved
        for (name, reference) in [("附加", "taxMinor"), ("小费/费用", "旧行")] {
            book.receiptItems.append(ReceiptItem(id: UUID(), receiptId: e.id, name: name, quantity: 1,
                                                 amountMinor: 12, sourceLineReference: reference))
        }
        XCTAssertNoThrow(try LedgerBackup.fishSnapshot(book))
        let other = Example()
        var receipt = other.receipt
        receipt.desktopRevision = nil
        receipt.payerPersonId = e.me.id
        book.receipts.append(receipt)
        book.receiptItems.append(ReceiptItem(id: UUID(), receiptId: other.id, name: "税费", quantity: 1,
                                            amountMinor: 12, sourceLineReference: nil))
        book.receiptItems.append(other.item)
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(book)) {
            XCTAssertEqual($0 as? LedgerBackup.SplitGap, .init(receiptIndex: 1, rowIndex: 1, missing: 301))
        }
        book.receipts[0].rawTotalMinor = 300
        book.receipts.reverse()
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(book)) {
            XCTAssertEqual($0 as? FishDraftIssue, .invalid)
        }
    }

    @MainActor
    func testLocalLegacyBookAcceptsCurrentMembersAndUnsplitItems() async throws {
        let e = Example()
        var legacy = e.saved
        legacy.receipts[0].desktopRevision = nil
        legacy.balanceBasis = [:]
        legacy.itemShares = []
        XCTAssertNil(legacy.retiredFishIDs)
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(legacy)
        let ledger = LedgerViewModel(storage: storage)
        var first = legacy.receipts[0]
        first.merchantName = "旧票改名"
        XCTAssertTrue(ledger.updateReceipt(first, items: [e.item], shares: []))
        XCTAssertTrue(ledger.itemShares.isEmpty)
        XCTAssertEqual(storage.persistedFishSnapshot(), ledger.currentSnapshot)

        let other = Example()
        var second = other.receipt
        second.desktopRevision = nil
        second.payerPersonId = e.friend.id
        var confirmations = 0
        ledger.recordReceipt(second, items: [other.item], shares: []) { confirmations += 1 }
        XCTAssertEqual(confirmations, 1)
        XCTAssertTrue(ledger.itemShares.isEmpty)
        XCTAssertEqual(storage.persistedFishSnapshot(), ledger.currentSnapshot)
        var own = other.share
        own.personId = e.me.id
        XCTAssertTrue(ledger.updateReceipt(second, items: [other.item], shares: [own]))
        XCTAssertTrue(ledger.updateReceipt(first, items: [e.item], shares: [e.share]))
        XCTAssertEqual(try ledger.durableFishSnapshot(), ledger.currentSnapshot)
        XCTAssertEqual(storage.writes, 5)
    }

    @MainActor
    func testPausedRecurringEditorReportsNoChangeWithoutWriting() async throws {
        let e = Example()
        let bill = RecurringBill(id: UUID(), displayName: "试算月费", currency: .usd, payerPersonId: e.me.id,
                                 category: nil, amountMinor: 123, schedule: .monthly(every: 1, anchorDay: 12),
                                 startDate: e.date, endDate: nil, isPaused: true, lastGeneratedOccurrence: nil,
                                 note: nil, createdAt: e.date)
        var book = e.seed
        book.recurringBills = [bill]
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(book)
        let ledger = LedgerViewModel(storage: storage)
        var changes = 0
        ledger.onFishChange = { changes += 1 }
        XCTAssertFalse(ledger.upsertRecurringBill(bill, generatingThrough: e.date))
        let editor = RecurringBillsView(ledgerViewModel: ledger)
        XCTAssertEqual(editor.saveBill(bill), "没有改动，无需保存。")
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(storage.writes, 1)
        XCTAssertNil(ledger.readOnlyReason)
        XCTAssertEqual(storage.persistedFishSnapshot(), book)
        XCTAssertEqual(try ledger.durableFishSnapshot(), book)
    }

    @MainActor
    func testUnchangedRuleStillCatchesUpAndFailedCatchUpIsNotANoOp() async throws {
        let e = Example()
        var bill = e.full.recurringBills[0]
        bill.amountMinor = 12_345
        var book = e.seed
        book.recurringBills = [bill]
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(book)
        let ledger = LedgerViewModel(storage: storage)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let due = try XCTUnwrap(calendar.date(byAdding: .month, value: 1, to: e.date))
        storage.rejectBooksWithReceipts = true
        XCTAssertFalse(ledger.upsertRecurringBill(bill, generatingThrough: due, calendar: calendar))
        XCTAssertEqual(ledger.currentSnapshot, book)
        XCTAssertEqual(ledger.readOnlyReason, .unverifiedWrite)
        let editor = RecurringBillsView(ledgerViewModel: ledger)
        XCTAssertEqual(editor.saveBill(bill), "未能确认保存结果，请重新打开账本核对。")
        XCTAssertEqual(storage.writes, 2)
        XCTAssertEqual(try ledger.durableFishSnapshot(), book)

        storage.rejectBooksWithReceipts = false
        XCTAssertTrue(ledger.upsertRecurringBill(bill, generatingThrough: due, calendar: calendar))
        XCTAssertEqual(ledger.receipts.count, 1)
        XCTAssertEqual(storage.writes, 3)
        XCTAssertEqual(storage.persistedFishSnapshot(), ledger.currentSnapshot)
        XCTAssertEqual(ledger.generateDueRecurringBills(now: due, calendar: calendar), 0)
    }

    @MainActor
    func testPeopleSetterCannotRemovePausedPayerBeforeNextOrdinarySave() async throws {
        let e = Example()
        var book = e.seed
        book.balanceBasis = [:]
        var bill = e.full.recurringBills[0]
        bill.payerPersonId = e.friend.id
        bill.isPaused = true
        book.recurringBills = [bill]
        let storage = DiskLedger(try temporaryDirectory().appendingPathComponent("ledger"))
        storage.saveSnapshot(book)
        let ledger = LedgerViewModel(storage: storage)
        XCTAssertFalse(ledger.deletePerson(id: e.friend.id))
        ledger.people.removeAll()
        XCTAssertEqual(ledger.people, [e.friend])
        let added = try XCTUnwrap(ledger.addPerson(name: "另一人"))
        ledger.people = [added]
        XCTAssertEqual(ledger.people, [e.friend, added])
        XCTAssertEqual(storage.persistedFishSnapshot()?.people, [e.friend, added])
        XCTAssertNoThrow(try LedgerBackup.makeBackupData(from: ledger.currentSnapshot))
        XCTAssertNoThrow(try ledger.durableFishSnapshot())
    }

    @MainActor
    func testRejectsBrokenGraphBeforeSaving() async throws {
        let root = try temporaryDirectory()
        let e = Example()
        let storage = DiskLedger(root.appendingPathComponent("ledger"))
        storage.saveSnapshot(e.seed)
        let ledger = LedgerViewModel(storage: storage)
        var changed = e.share
        changed.amountMinor -= 1
        XCTAssertThrowsError(try ledger.commitFish(receipt: e.receipt, items: [e.item], shares: [changed]))
        changed = e.share
        changed.personId = UUID()
        XCTAssertThrowsError(try ledger.commitFish(receipt: e.receipt, items: [e.item], shares: [changed]))
        XCTAssertThrowsError(try ledger.commitFish(receipt: e.receipt, items: [e.item, e.item], shares: [e.share]))
        XCTAssertEqual(storage.loadSnapshot(), e.seed)
        XCTAssertEqual(try ledger.durableFishSnapshot(), e.seed)
    }
}

private final class DiskLedger: LedgerStateStoring {
    let file: URL
    var destination: URL
    var changeShareOnWrite = false
    var rejectBooksWithReceipts = false
        var preview: LedgerSnapshot?
        var loseReadAfterNextWrite = false
        private var loseNextRead = false
        private(set) var writes = 0

    init(_ file: URL) {
        self.file = file
        self.destination = file
    }

    func loadSnapshot() -> LedgerSnapshot? {
            preview ?? persistedFishSnapshot()
        }

        func persistedFishSnapshot() -> LedgerSnapshot? {
            if loseNextRead {
                loseNextRead = false
                return nil
            }
            return try? LedgerSnapshot.decodeStored(Data(contentsOf: file))
    }

    func fishCanStartEmpty() -> Bool { !FileManager.default.fileExists(atPath: file.path) }

    func saveSnapshot(_ snapshot: LedgerSnapshot) {
            writes += 1
            if rejectBooksWithReceipts && !snapshot.receipts.isEmpty { return }
            loseNextRead = loseReadAfterNextWrite
            loseReadAfterNextWrite = false
        var copy = snapshot
        if changeShareOnWrite { copy.itemShares[0].amountMinor -= 1 }
        try? JSONEncoder().encode(copy).write(to: destination, options: .atomic)
    }
}
