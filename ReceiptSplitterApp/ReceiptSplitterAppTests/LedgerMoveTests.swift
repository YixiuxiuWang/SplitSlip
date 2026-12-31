import XCTest
import SwiftData
import UIKit
import ReceiptSplitterCore
@testable import ReceiptSplitterApp

@MainActor
enum MoveFixture {
    static let date = Date(timeIntervalSince1970: 1_617_321_600)
    static func person(_ name: String, me: Bool = false) -> Person {
        Person(id: UUID(), name: name, themeColorHex: AppTheme.primaryHex, isSelf: me, createdAt: date)
    }

    static func add(_ i: Int, to book: inout LedgerSnapshot, rows: Int = 1, source: ReceiptSource = .manual,
                    id: UUID = UUID(), delta: Int = 0) {
        let day = date.addingTimeInterval(Double(i * 19 + i / 6) * 86400)
        let names = ["云朵超市", "海盐面包", "松果小铺", "河畔果园", "星星书店"]
        let payer = i % 3 == 0 ? book.selfPerson : book.people.first ?? book.selfPerson
        let receipt = Receipt(id: id, merchantName: names[i % names.count], date: day,
            currency: i % 2 == 0 ? .usd : .rmb, payerPersonId: payer.id, source: source,
            rawTotalMinor: rows * 1200 + delta, taxMinor: 0, tipMinor: 0, discountMinor: 0,
            rawOCRLayout: nil, createdAt: day, updatedAt: day, category: .groceries)
        book.receipts.append(receipt)
        for _ in 0..<rows {
            let index = book.receiptItems.count
            let item = ReceiptItem(id: UUID(), receiptId: id, name: "APPLE", quantity: 1, amountMinor: 1200, sourceLineReference: nil)
            book.receiptItems.append(item)
            let split = !book.people.isEmpty && index < 488
            book.itemShares.append(.init(id: UUID(), receiptItemId: item.id, personId: book.selfPerson.id,
                amountMinor: split ? 600 : 1200, isManualOverride: false))
            if split {
                book.itemShares.append(.init(id: UUID(), receiptItemId: item.id, personId: book.people[index % book.people.count].id,
                    amountMinor: 600, isManualOverride: false))
            }
        }
    }

    static func book(full: Bool) -> LedgerSnapshot {
        let me = person("自己", me: true)
        let people = ["小草", "白云", "小河", "小山", "青草", "蓝天", "花朵", "树叶", "水滴", "石桥"].prefix(full ? 10 : 2).map { person($0) }
        var old = LedgerSnapshot(selfPerson: me, people: people, balanceBasis: [people[0].id: .init(usd: 70, rmb: -44)],
            settlements: [], receipts: [], receiptItems: [], itemShares: [])
        for i in 0..<(full ? 106 : 3) {
            add(i, to: &old, rows: full ? (i < 33 ? 6 : 5) : 1, delta: i < 3 ? [2, -6, 10][i] : 0)
        }
        guard full else { return old }
        old.balanceBasis = Dictionary(uniqueKeysWithValues: people.map { ($0.id, .zero) })
        for i in 0..<10 {
            old.settlements.append(.init(id: UUID(), fromPersonId: people[i % people.count].id, toPersonId: me.id, currency: .usd,
                amountMinor: i + 1, date: date, note: nil, createdAt: date))
        }
        old.pantryProfiles = (0..<101).map { .init(strictKey: "商品\($0)", looseKey: "商品\($0)", displayName: "商品\($0)", updatedAt: date) }
        old.pantryStockRecords = old.receiptItems.prefix(168).map { .init(receiptItemId: $0.id, finishedAt: date, updatedAt: date) }
        old.excludedPantryReceiptItemIDs = old.receiptItems.prefix(457).map(\.id)
        old.recurringBills = [.init(id: UUID(), displayName: "云朵超市", currency: .usd, payerPersonId: me.id,
            category: nil, amountMinor: 1200, schedule: .monthly(every: 1, anchorDay: 2), startDate: date,
            endDate: nil, isPaused: false, lastGeneratedOccurrence: date, note: nil, createdAt: date)]
        return old
    }

    static func photos() -> [MovePhoto] {
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 144)).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 144))
            ("MARKET\n----------\nApple  2.00\nPear   3.00\n----------\nTotal  5.00" as NSString)
                .draw(at: CGPoint(x: 5, y: 10), withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 12, weight: .medium)])
        }
        return ["风车小店", "森林书屋", "花园果铺", "面包工坊", "彩虹商场"].map {
            MovePhoto(id: UUID(), merchantName: $0, dateISO8601: "2026-10-01", currency: .usd, totalMinor: 500, originalImageJPEG: jpeg)
        }
    }

    static func data(_ book: LedgerSnapshot, padding: Bool = false) throws -> Data {
        var raw = try object(book)
        if var profiles = raw["pantryProfiles"] as? [[String: Any]] {
            for i in profiles.indices {
                for key in ["unitGramsSource", "gramsPerMilliliterSource", "nutritionSource"] { profiles[i][key] = "manual" }
            }
            raw["pantryProfiles"] = profiles
        }
        if var bills = raw["recurringBills"] as? [[String: Any]] {
            for i in bills.indices { bills[i]["timeZoneIdentifier"] = TimeZone.current.identifier }
            raw["recurringBills"] = bills
        }
        raw["eggPurchasePreferences"] = []
        raw["eggPurchaseConfirmations"] = []
        var names = Dictionary(uniqueKeysWithValues: (0..<718).map { ("name\($0)", ["name": "果子\($0)"]) })
        names["apple"] = ["name": "苹果", "icon": "🍎"]
        let categories = Dictionary(uniqueKeysWithValues: (0..<19).map { ("shop\($0)", ["category": "groceries", "source": "user"]) })
        var package: [String: Any] = ["format": "xiaoyu.move", "version": 1, "snapshot": raw,
            "defaultCurrency": "RMB", "translations": names, "merchantCategories": categories,
            "receipts": try photos().map { try object($0) }]
        if padding {
            let length = try JSONSerialization.data(withJSONObject: package).count
            package["future"] = String(repeating: "x", count: max(0, 1_500_000 - length))
        }
        return try JSONSerialization.data(withJSONObject: package)
    }

    static func object(_ value: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }
}

final class LedgerMoveTests: XCTestCase {
    private final class Store: LedgerStateStoring {
        var saved: LedgerSnapshot?
        var fail = false
        var writes = 0
        func fishCanStartEmpty() -> Bool { saved == nil }
        func loadSnapshot() -> LedgerSnapshot? { saved }
        func saveSnapshot(_ snapshot: LedgerSnapshot) {
            writes += 1
            if !fail { saved = snapshot }
        }
    }

    @MainActor func testFullMoveBalancesWireAndFish() async throws {
        let key = UUID().uuidString
        let defaults = UserDefaults(suiteName: key)!
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set(["name1": ["name": "原名"]], forKey: MoveExtras.namesKey)
        defaults.set(["shop1": ["category": "home"]], forKey: MoveExtras.categoriesKey)
        let store = UserDefaultsLedgerStateStore(userDefaults: defaults)
        let ledger = LedgerViewModel(storage: store)
        let me = ledger.selfPerson
        let old = MoveFixture.book(full: true)
        let bytes = try MoveFixture.data(old, padding: true)
        let start = Date()
        let input = try MovePackage.read(bytes)
        let plan = try MovePlan.make(input, into: ledger.currentSnapshot)
        let elapsed = Date().timeIntervalSince(start)
        print("Move preview \(bytes.count) bytes in \(elapsed) seconds")
        XCTAssertLessThan(elapsed, 1)
        XCTAssertEqual(plan.result.moveHistory?.profileSources.count, 101)
        XCTAssertEqual(plan.result.moveHistory?.profileSources[old.pantryProfiles[0].id.uuidString]?["nutritionSource"], "manual")
        XCTAssertTrue(input.ignored.contains("eggPurchaseConfirmations"))
        XCTAssertEqual(plan.added.count, 106)
        XCTAssertEqual(plan.comparisons.count, 10)
        XCTAssertTrue(plan.comparisons.allSatisfy { $0.before == $0.after })
        try ledger.commitMove(plan, defaults: defaults)
        let loaded = LedgerViewModel(storage: store)
        XCTAssertEqual(loaded.currentSnapshot, plan.result)
        XCTAssertEqual(loaded.selfPerson, me)
        XCTAssertEqual(loaded.people.count, 10)
        XCTAssertEqual(loaded.receiptItems.count, 563)
        XCTAssertEqual(loaded.itemShares.count, 1051)
        XCTAssertEqual(loaded.settlements.count, 10)
        XCTAssertEqual(loaded.pantryProfiles.count, 101)
        XCTAssertEqual(loaded.pantryStockRecords.count, 168)
        XCTAssertEqual(loaded.pantryItems.count, 106)
        XCTAssertTrue(Set(loaded.pantryStockBatches(includeNonPerishable: true).map(\.id)).isDisjoint(with: old.excludedPantryReceiptItemIDs!))
        XCTAssertEqual(loaded.recurringBills.first?.payerPersonId, me.id)
        XCTAssertEqual(loaded.moveHistory?.pending.count, 5)
        let other = Store()
        other.saved = old
        let legacy = LedgerViewModel(storage: other)
        for person in old.people {
            XCTAssertEqual(loaded.balances[person.id], legacy.balances[person.id])
        }
        XCTAssertEqual(UserDefaultsReceiptItemTranslationCache(defaults: defaults).translation(forNormalizedName: "apple")?.name, "苹果")
        XCTAssertEqual(UserDefaultsReceiptItemTranslationCache(defaults: defaults).translation(forNormalizedName: "name1")?.name, "原名")
        XCTAssertEqual(UserDefaultsMerchantCategoryMemory(defaults: defaults).category(forMerchantKey: "shop1")?.category, .home)
        XCTAssertEqual(defaults.dictionary(forKey: MoveExtras.categoriesKey)?.count, 19)
        XCTAssertEqual(defaults.string(forKey: MoveExtras.currencyKey), "RMB")
        let wire = try LedgerBackup.fishSnapshot(loaded.currentSnapshot)
        let json = String(decoding: try JSONEncoder().encode(wire), as: UTF8.self)
        for field in ["moveHistory", "excludedPantryReceiptItemIDs", "retiredFishIDs", "unitGramsSource", "originalImageJPEG", "translations"] {
            XCTAssertFalse(json.contains(field))
        }
        XCTAssertEqual(loaded.receipts.prefix(3).map(\.rawTotalMinor), [7202, 7194, 7210])
        XCTAssertEqual(wire.receipts.prefix(3).map(\.rawTotalMinor), [7200, 7200, 7200])
        var draft = plan.base
        MoveFixture.add(0, to: &draft)
        let graph = try XCTUnwrap(FishGraph.read(draft.receipts[0].id, in: draft))
        let intent = FishIntent(id: graph.receipt.id, revision: 1, detail: nil, before: nil, after: graph, settlement: nil, summary: nil)
        let candidate = try intent.candidate(in: loaded.durableFishSnapshot())
        let saved = try loaded.commitFish(candidate)
        XCTAssertEqual(saved.receipts.count, 107)
        XCTAssertEqual(saved.moveHistory, plan.result.moveHistory)
    }

    @MainActor func testMergeRepeatEditsDeletionAndPossibleDuplicates() async throws {
        let store = Store()
        var base = LedgerViewModel(storage: store).currentSnapshot
        let friend = MoveFixture.person(" 小草 ")
        base.people = [friend]
        MoveFixture.add(30, to: &base)
        MoveFixture.add(31, to: &base)
        store.saved = base
        let ledger = LedgerViewModel(storage: store)
        var old = MoveFixture.book(full: false)
        func preview() throws -> MovePlan { try MovePlan.make(.init(old: old), into: ledger.currentSnapshot) }
        let first = try preview()
        try ledger.commitMove(first)
        XCTAssertEqual(ledger.people.count, 2)
        XCTAssertEqual(Array(ledger.receipts.prefix(2)), base.receipts)
        XCTAssertEqual(ledger.receipts[3].payerPersonId, friend.id)
        XCTAssertEqual(first.comparisons[0].match, friend)
        let second = try preview()
        XCTAssertEqual(second.result, first.result)
        try ledger.commitMove(second)
        XCTAssertEqual(store.writes, 1)
        MoveFixture.add(4, to: &old)
        let plus = try preview()
        XCTAssertEqual(plus.added.count, 1)
        try ledger.commitMove(plus)
        old.receipts[0].merchantName = "旧账更正"
        let revised = try preview()
        XCTAssertEqual(revised.updated.count, 1)
        try ledger.commitMove(revised)
        var local = try XCTUnwrap(FishGraph.read(old.receipts[0].id, in: ledger.currentSnapshot))
        local.receipt.merchantName = "我改的"
        XCTAssertTrue(ledger.updateReceipt(local.receipt, items: local.receiptItems, shares: local.itemShares))
        XCTAssertTrue(ledger.deleteReceipt(id: old.receipts[1].id))
        MoveFixture.add(30, to: &old)
        let conflict = try preview()
        XCTAssertEqual(conflict.deleted.map(\.id), [old.receipts[1].id])
        XCTAssertEqual(conflict.conflicts.map(\.id), [local.receipt.id])
        XCTAssertEqual(conflict.possible.count, 1)
        XCTAssertEqual(conflict.result, ledger.currentSnapshot)
        let chosen = try MovePlan.make(.init(old: old), into: ledger.currentSnapshot, include: [old.receipts.last!.id])
        XCTAssertEqual(chosen.added.count, 1)
        let step = try XCTUnwrap(ledger.commitMove(chosen))
        try ledger.restoreHistory(ledger.historyPlan(step, wholeBook: false))
        var restored = conflict.base
        restored.retiredFishIDs = Set((restored.retiredFishIDs ?? []) + chosen.added.map(\.id))
            .sorted { $0.uuidString < $1.uuidString }
        XCTAssertEqual(ledger.currentSnapshot, restored)
    }

    @MainActor func testRecurringAndPhotoResolution() async throws {
        var old = MoveFixture.book(full: true)
        old.receipts[0].source = .recurring
        var base = LedgerViewModel(storage: Store()).currentSnapshot
        var bill = old.recurringBills[0]
        bill.payerPersonId = base.selfPerson.id
        bill.lastGeneratedOccurrence = nil
        base.recurringBills = [bill]
        MoveFixture.add(0, to: &base, source: .recurring)
        let package = MovePackage(old: old, photos: MoveFixture.photos())
        let plan = try MovePlan.make(package, into: base)
        XCTAssertEqual(plan.existing.count, 1)
        XCTAssertEqual(plan.result.receipts.count, 106)
        XCTAssertEqual(plan.result.recurringBills[0].lastGeneratedOccurrence, MoveFixture.date)
        let store = Store()
        store.saved = plan.result
        let ledger = LedgerViewModel(storage: store)
        XCTAssertEqual(ledger.generateDueRecurringBills(now: MoveFixture.date), 0)
        ledger.dismissMovePhoto(package.photos[0].id)
        var draft = LedgerViewModel(storage: Store()).currentSnapshot
        MoveFixture.add(25, to: &draft, id: package.photos[1].id)
        ledger.recordReceipt(draft.receipts[0], items: draft.receiptItems, shares: draft.itemShares)
        XCTAssertEqual(store.saved?.moveHistory?.pending.count, 3)
        XCTAssertEqual(try MovePlan.make(package, into: ledger.currentSnapshot).result.moveHistory?.pending.count, 3)
    }

    @MainActor func testDropAndStalePreview() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        let file = MoveFile(url: url)
        let input = try MoveFixture.data(MoveFixture.book(full: false))
        try input.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try file.read(), input)
        try file.removeDrop(matching: input)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertThrowsError(try file.removeDrop(matching: Data(), drop: url))
        let store = Store()
        let ledger = LedgerViewModel(storage: store)
        let plan = try MovePlan.make(MovePackage.read(file.read()), into: ledger.currentSnapshot)
        _ = ledger.addPerson(name: "本机新朋友")
        let actual = ledger.currentSnapshot
        XCTAssertThrowsError(try ledger.commitMove(plan))
        XCTAssertEqual(store.saved, actual)
        try file.removeDrop(matching: input, drop: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(MoveFile.drop.lastPathComponent, "搬家包.json")
    }

    @MainActor func testWireRoundingLimitsAndUnknownBalanceColumn() async throws {
        var old = MoveFixture.book(full: false)
        var object = try MoveFixture.object(old)
        var pairs = object["balanceBasis"] as! [Any]
        var totals = pairs[1] as! [String: Any]
        totals["anotherCurrency"] = 9
        pairs[1] = totals
        object["balanceBasis"] = pairs
        XCTAssertThrowsError(try MovePackage.read(JSONSerialization.data(withJSONObject: object))) {
            XCTAssertTrue($0.localizedDescription.contains("balanceBasis.anotherCurrency"))
        }
        old.receipts[0].rawTotalMinor = 1212
        XCTAssertEqual(try LedgerBackup.fishSnapshot(old).receipts.first?.rawTotalMinor, 1200)
        old.receipts[0].rawTotalMinor = 1213
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(old))
        XCTAssertEqual(LedgerBackup.mismatches(old).map(\.difference), [-13])
        old.receipts[0].rawTotalMinor = 20100
        old.receiptItems[0].amountMinor = 20000
        old.itemShares[0].amountMinor = 19400
        XCTAssertEqual(try LedgerBackup.fishSnapshot(old).receipts.first?.rawTotalMinor, 20000)
        old.receipts[0].rawTotalMinor = 20101
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(old))
        XCTAssertEqual(LedgerBackup.mismatches(old).first?.receipt.id, old.receipts[0].id)
    }

    @MainActor func testBadInputAndAtomicFailure() async throws {
        var old = MoveFixture.book(full: false)
        XCTAssertEqual(try MovePackage.read(JSONEncoder().encode(old)).old, old)
        XCTAssertEqual(try MovePackage.read(LedgerBackup.makeBackupData(from: old)).old, old)
        for bad in ["{", "{}", #"{"format":"other","snapshot":{}}"#, #"{"format":"xiaoyu.move","version":2,"snapshot":{}}"#] {
            XCTAssertThrowsError(try MovePackage.read(Data(bad.utf8))) { XCTAssertTrue($0 is MoveProblem) }
        }
        var object = try MoveFixture.object(old)
        for key in ["people", "receipts", "itemShares", "receiptItems"] {
            var entries = object[key] as! [[String: Any]]
            entries[0]["unknownFee"] = 3
            var broken = object
            broken[key] = entries
            XCTAssertThrowsError(try MovePackage.read(JSONSerialization.data(withJSONObject: broken))) {
                XCTAssertTrue($0.localizedDescription.contains("\(key).unknownFee"))
            }
        }
        object["newSection"] = true
        XCTAssertTrue(try MovePackage.read(JSONSerialization.data(withJSONObject: object)).ignored.contains("newSection"))
        old.receipts[0].rawTotalMinor = 2000
        let store = Store()
        var base = LedgerViewModel(storage: store).currentSnapshot
        MoveFixture.add(90, to: &base)
        store.saved = base
        let ledger = LedgerViewModel(storage: store)
        let input = MovePackage(old: old, photos: MoveFixture.photos(),
            extras: .init(merchantCategories: ["shop": ["category": "home"]], translations: ["apple": ["name": "苹果"]], defaultCurrency: .rmb))
        let plan = try MovePlan.make(input, into: base)
        XCTAssertThrowsError(try LedgerBackup.fishSnapshot(plan.result))
        XCTAssertEqual(LedgerBackup.mismatches(plan.result).first?.difference, -800)
        let key = UUID().uuidString
        let defaults = UserDefaults(suiteName: key)!
        defer { defaults.removePersistentDomain(forName: key) }
        store.fail = true
        XCTAssertThrowsError(try ledger.commitMove(plan, defaults: defaults))
        XCTAssertNil(defaults.object(forKey: MoveExtras.namesKey))
        XCTAssertNil(defaults.object(forKey: MoveExtras.categoriesKey))
        XCTAssertNil(defaults.object(forKey: MoveExtras.currencyKey))
        XCTAssertEqual(ledger.currentSnapshot, base)
        XCTAssertEqual(store.saved, base)
        XCTAssertEqual(store.writes, 1)
    }
}

extension LedgerMoveTests {
    private enum ProbeIssue: Error { case check }

    // This opt-in path never reports payloads or errors supplied by the input.
    @MainActor func testMoveProbe() throws {
        guard let path = ProcessInfo.processInfo.environment["MOVE_FILE"], !path.isEmpty else {
            throw XCTSkip("MOVE_FILE 未提供")
        }
        try verifyMoveFile(path)
    }

    #if DEBUG && targetEnvironment(simulator)
    @MainActor func testSyntheticMoveProbe() throws {
        let base = LedgerViewModel(storage: Store()).currentSnapshot
        let sample = FishUIFixture.ledger.sample(base: base, count: 106)
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(sample).write(to: file, options: .atomic)
        try verifyMoveFile(file.path, synthetic: true)
    }
    #endif

    @MainActor private func verifyMoveFile(_ path: String, synthetic: Bool = false) throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            do { try FileManager.default.removeItem(at: root) }
            catch { XCTFail("MOVE-PROBE cleanup=false") }
        }
        var stage = "setup"
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            guard let defaults = UserDefaults(suiteName: suite) else { throw ProbeIssue.check }
            let journal = root.appending(path: "history")
            func reopen() throws -> LedgerViewModel {
                let config = ModelConfiguration(url: root.appending(path: "ledger.store"), cloudKitDatabase: .none)
                let container = try ModelContainer(for: LedgerSnapshotRecord.self, configurations: config)
                let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
                return LedgerViewModel(storage: store, history: LedgerHistory(file: journal))
            }
            var timings = [String]()
            var last = Date()
            func mark(_ name: String) {
                timings.append("\(name)Ms=\(Int(Date().timeIntervalSince(last) * 1000))")
                last = Date()
            }
            stage = "read"
            let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL.documentsDirectory.appending(path: path)
            let input = try MovePackage.read(Data(contentsOf: file))
            mark("read")
            stage = "preview"
            var ledger = try reopen()
            let base = ledger.currentSnapshot
            let plan = try MovePlan.make(input, into: base)
            mark("preview")
            let balancesOK = plan.comparisons.allSatisfy { $0.before == $0.after }
            let book = plan.result
            print("MOVE-PROBE added=\(plan.added.count) updated=\(plan.updated.count) existing=\(plan.existing.count) conflicts=\(plan.conflicts.count) deleted=\(plan.deleted.count) possible=\(plan.possible.count) pending=\(book.moveHistory?.pending.count ?? 0) people=\(book.people.count + 1) settlements=\(book.settlements.count) notices=\(plan.notices.count)")
            let rows = Dictionary(grouping: book.receiptItems, by: \.receiptId)
            let gaps = book.receipts.compactMap { LedgerBackup.totalDifference($0, rows[$0.id] ?? []) }
                .filter { $0 != 0 }.map { abs($0) }
            let counts = Dictionary(grouping: gaps, by: { $0 }).mapValues(\.count)
            let distribution = counts.keys.sorted().map { "\($0)x\(counts[$0] ?? 0)" }.joined(separator: ",")
            let canSync = (try? LedgerBackup.fishSnapshot(book)) != nil
            if synthetic {
                XCTAssertTrue(canSync)
                XCTAssertTrue(gaps.isEmpty)
                XCTAssertTrue(balancesOK)
                XCTAssertEqual(plan.added.count, 106)
                XCTAssertEqual(book.people.count, 10)
            }
            print("MOVE-PROBE balancesOK=\(balancesOK) sync=\(canSync) differences=\(gaps.count) minorUnitsByCount=\(distribution)")
            stage = "commit"
            last = Date()
            guard let move = try ledger.commitMove(plan, defaults: defaults) else { throw ProbeIssue.check }
            mark("commit")
            stage = "reopen"
            ledger = try reopen()
            guard ledger.currentSnapshot == book, ledger.history.steps.count == 2,
                  ledger.moveHistory?.pending.allSatisfy({ ledger.history.moveImages.read($0) != nil }) ?? true
            else { throw ProbeIssue.check }
            mark("reopen")
            stage = "undo"
            try ledger.restoreHistory(ledger.historyPlan(move, wholeBook: false))
            mark("undo")
            ledger = try reopen()
            var restored = base
            restored.retiredFishIDs = book.fishKeys.sorted { $0.uuidString < $1.uuidString }
            guard ledger.currentSnapshot == restored, ledger.history.steps.count == 3 else { throw ProbeIssue.check }
            mark("reopen")
            stage = "repeat"
            let second = try MovePlan.make(input, into: ledger.currentSnapshot)
            try ledger.commitMove(second, defaults: defaults)
            mark("repeat")
            ledger = try reopen()
            guard ledger.currentSnapshot == book, ledger.history.steps.count == 4 else { throw ProbeIssue.check }
            mark("reopen")
            stage = "edit"
            guard let selected = book.receipts.first(where: {
                $0.rawTotalMinor < LedgerBackup.maxFishInteger && $0.taxMinor < LedgerBackup.maxFishInteger
            }), var graph = FishGraph.read(selected.id, in: book) else { throw ProbeIssue.check }
            graph.receipt.rawTotalMinor += 1
            graph.receipt.taxMinor += 1
            last = Date()
            guard ledger.updateReceipt(graph.receipt, items: graph.receiptItems, shares: graph.itemShares),
                  let edit = ledger.history.steps.last else { throw ProbeIssue.check }
            mark("edit")
            stage = "undoEdit"
            try ledger.restoreHistory(ledger.historyPlan(edit, wholeBook: false))
            mark("undoEdit")
            ledger = try reopen()
            let steps = ledger.history.steps
            let clean = ledger.history.warning == nil &&
                steps.map(\.origin) == [.start, .migration, .rollback, .migration, .phone, .rollback]
            let bytes = try journal.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            mark("reopen")
            print("MOVE-PROBE \(timings.joined(separator: " ")) steps=\(steps.count) clean=\(clean) bytes=\(bytes)")
            guard clean, ledger.currentSnapshot == book, balancesOK else { throw ProbeIssue.check }
        } catch {
            XCTFail("MOVE-PROBE \(stage)=false")
        }
    }
}

extension LedgerMoveTests {
    @MainActor func testJoinedPerformance() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let config = ModelConfiguration(url: root.appending(path: "book.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: LedgerSnapshotRecord.self, configurations: config)
        let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
        let url = root.appending(path: "history")
        let history = LedgerHistory(file: url)
        let ledger = LedgerViewModel(storage: store, history: history)
        let input = try MovePackage.read(MoveFixture.data(MoveFixture.book(full: true)))
        try ledger.commitMove(MovePlan.make(input, into: ledger.currentSnapshot), defaults: defaults)
        XCTAssertEqual(ledger.moveHistory?.pending.count, 5)
        XCTAssertEqual(ledger.receipts.count, 106)
        var g = try XCTUnwrap(FishGraph.read(ledger.receipts[1].id, in: ledger.currentSnapshot))
        g.receipt.rawTotalMinor += 1
        g.receipt.taxMinor += 1
        let begin = Date()
        let saved = ledger.updateReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares)
        let edit = Date().timeIntervalSince(begin)
        XCTAssertTrue(saved)
        XCTAssertEqual(history.steps.count, 3)
        var book = ledger.currentSnapshot
        for i in 3...3000 {
            var next = book
            next.receipts[i % 106].merchantName = "小店\(i)"
            history.record(from: book, to: next, origin: .phone)
            book = next
        }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let replayStore = Store()
        replayStore.saved = book
        let start = Date()
        let reopened = LedgerViewModel(storage: replayStore, history: LedgerHistory(file: url))
        let cold = Date().timeIntervalSince(start)
        XCTAssertEqual(reopened.history.steps.count, 3001)
        XCTAssertNil(reopened.history.warning)
        print("JOIN-METRICS saveMs=\(Int(edit * 1000)) size=\(size) coldMs=\(Int(cold * 1000))")
        UISnapshotHarnessTests.timeHistory(reopened, step: reopened.history.steps[2949])
    }

    @MainActor func testImportTitlesAndPhoneSummaries() throws {
        let store = Store()
        let ledger = LedgerViewModel(storage: store)
        var old = MoveFixture.book(full: false)
        func run() throws -> HistoryStep {
            let plan = try MovePlan.make(.init(old: old), into: ledger.currentSnapshot)
            return try XCTUnwrap(ledger.commitMove(plan))
        }
        let step = try run()
        XCTAssertEqual(step.origin, .migration)
        XCTAssertEqual(step.title, "从旧 App 搬来 3 笔")
        old.receipts[1].merchantName = "更正"
        XCTAssertEqual(try run().title, "更新了 1 笔")
        MoveFixture.add(20, to: &old)
        old.receipts[0].merchantName = "店名"
        XCTAssertEqual(try run().title, "从旧 App 搬来 1 笔，更新了 1 笔")
        var g = try XCTUnwrap(FishGraph.read(old.receipts[2].id, in: ledger.currentSnapshot))
        func save() -> String {
            XCTAssertTrue(ledger.updateReceipt(g.receipt, items: g.receiptItems, shares: g.itemShares))
            return ledger.history.steps.last?.title ?? ""
        }
        g.receipt.merchantName = "超市"
        XCTAssertEqual(save(), "超市：店名改了")
        g.receipt.category = .home
        XCTAssertEqual(save(), "超市：分类改了")
        g.receipt.date = .now
        XCTAssertEqual(save(), "超市：日期改了")
        g.receipt.payerPersonId = ledger.selfPerson.id
        XCTAssertEqual(save(), "超市：付款人改了")
        g.receiptItems[0].name = "饼干"
        XCTAssertEqual(save(), "超市：条目改了")
        g.itemShares[0].amountMinor += 2
        g.itemShares[1].amountMinor -= 2
        XCTAssertEqual(save(), "超市：分摊改了")
        g.receipt.rawTotalMinor += 1
        g.receiptItems[0].amountMinor += 1
        g.itemShares[0].amountMinor += 1
        XCTAssertEqual(save(), "超市：$12.10 → $12.11等 3 处")
        ledger.replaceLedger(with: old)
        XCTAssertEqual(ledger.history.steps.last?.title, "导入了一份备份（4 笔）")
    }
}

extension LedgerMoveTests {
    @MainActor func testPreviewComparesIndependentOriginalAndMergedBalances() throws {
        let friend = MoveFixture.person("小桥")
        let here = MoveFixture.person("小桥")
        var old = LedgerViewModel(storage: HistoryTestStore()).currentSnapshot
        old.people = [friend]
        old.balanceBasis = [friend.id: .init(usd: 200, rmb: -30)]
        let graph = HistorySamples.graph(old, name: "餐馆", amount: 500)
        HistorySamples.insert(graph, into: &old)
        old.settlements = [.init(id: UUID(), fromPersonId: friend.id, toPersonId: old.selfPerson.id,
                                 currency: .usd, amountMinor: 100, date: MoveFixture.date,
                                 note: nil, createdAt: MoveFixture.date)]
        let independent = LedgerViewModel(selfPerson: old.selfPerson, people: old.people,
            initialBalances: old.balanceBasis, settlements: old.settlements, receipts: old.receipts,
            receiptItems: old.receiptItems, itemShares: old.itemShares)
        let original = try XCTUnwrap(independent.balances[friend.id])
        XCTAssertEqual(original, .init(usd: 600, rmb: -30))
        var local = LedgerViewModel(storage: HistoryTestStore()).currentSnapshot
        local.people = [here]
        local.balanceBasis = [here.id: .init(usd: -70, rmb: 80)]
        let plan = try MovePlan.make(.init(old: old), into: local)
        let comparison = try XCTUnwrap(plan.comparisons.first { $0.person.id == friend.id })
        XCTAssertEqual(comparison.match?.id, here.id)
        XCTAssertEqual(comparison.before, original)
        XCTAssertEqual(comparison.after, .init(usd: 530, rmb: 50))
        XCTAssertNotEqual(comparison.before, comparison.after)
    }
}

extension MoveFixture {
    static func reopen(at journal: URL) throws -> LedgerViewModel {
        let url = journal.deletingLastPathComponent().appending(path: "book.store")
        let config = ModelConfiguration(url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: LedgerSnapshotRecord.self, configurations: config)
        let store = SwiftDataLedgerStateStore(modelContext: ModelContext(container), migratingFrom: nil)
        return LedgerViewModel(storage: store, history: LedgerHistory(file: journal))
    }
}

extension LedgerMoveTests {
    @MainActor func testInterruptedMoveRetryUndoAndRemigrateOnDisk() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let journal = root.appending(path: "history")
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let ada: Person, owner: Person, local: FishGraph
        do {
            let ledger = try MoveFixture.reopen(at: journal)
            owner = ledger.selfPerson
            ada = try XCTUnwrap(ledger.addPerson(name: "Ada"))
            local = HistorySamples.graph(ledger.currentSnapshot, name: "Lake", amount: 71)
            ledger.recordReceipt(local.receipt, items: local.receiptItems, shares: local.itemShares)
        }
        let me = MoveFixture.person("Alex", me: true), alias = MoveFixture.person("Ada")
        let ben = MoveFixture.person("Ben")
        var old = LedgerSnapshot(selfPerson: me, people: [alias, ben], balanceBasis: [
            alias.id: .init(usd: -11, rmb: 13), ben.id: .init(usd: 17, rmb: -19)
        ], settlements: [], receipts: [], receiptItems: [], itemShares: [])
        var lunch = HistorySamples.graph(old, name: "Hill", amount: 503)
        lunch.itemShares[0].amountMinor = 301
        lunch.itemShares.append(.init(id: UUID(), receiptItemId: lunch.receiptItems[0].id,
                                     personId: ben.id, amountMinor: 202, isManualOverride: true))
        var ride = HistorySamples.graph(old, name: "Cab", amount: 407)
        ride.receipt.currency = .rmb
        ride.receipt.payerPersonId = ben.id
        ride.itemShares[0].personId = me.id
        HistorySamples.insert(lunch, into: &old)
        HistorySamples.insert(ride, into: &old)
        let day = MoveFixture.date
        old.settlements = [
            .init(id: UUID(), fromPersonId: alias.id, toPersonId: me.id, currency: .usd,
                  amountMinor: 37, date: day, note: nil, createdAt: day),
            .init(id: UUID(), fromPersonId: me.id, toPersonId: ben.id, currency: .rmb,
                  amountMinor: 43, date: day, note: nil, createdAt: day)
        ]
        let jpeg = try XCTUnwrap(MoveFixture.photos().first?.originalImageJPEG)
        let photos = ["Bay", "Elm"].map {
            MovePhoto(id: UUID(), merchantName: $0, dateISO8601: "2026-01-01", currency: .usd,
                      totalMinor: 101, originalImageJPEG: jpeg)
        }
        var input = try MovePackage.read(JSONEncoder().encode(old))
        input.photos = photos

        // Expected references are assigned directly, independently of the merge plan.
        lunch.receipt.payerPersonId = owner.id
        lunch.itemShares[0].personId = ada.id
        ride.itemShares[0].personId = owner.id
        var payments = old.settlements
        payments[0].fromPersonId = ada.id
        payments[0].toPersonId = owner.id
        payments[1].fromPersonId = owner.id
        func check(_ ledger: LedgerViewModel, moved: Bool) {
            let graphs = moved ? [local, lunch, ride] : [local]
            XCTAssertNil(ledger.history.warning)
            XCTAssertEqual(ledger.selfPerson, owner)
            XCTAssertEqual(ledger.people, moved ? [ada, ben] : [ada])
            XCTAssertEqual(ledger.receipts, graphs.map(\.receipt))
            XCTAssertEqual(ledger.receiptItems, graphs.flatMap(\.receiptItems))
            let shares = graphs.flatMap(\.itemShares)
            XCTAssertEqual(ledger.itemShares.count, shares.count)
            XCTAssertEqual(Set(ledger.itemShares), Set(shares))
            XCTAssertEqual(ledger.settlements, moved ? payments : [])
            XCTAssertEqual(ledger.moveHistory?.pending.map(\.id) ?? [], moved ? photos.map(\.id) : [])
            if moved {
                for photo in photos {
                    XCTAssertEqual(ledger.history.moveImages.read(PendingMovePhoto(photo)), photo.originalImageJPEG)
                }
                // Ada USD 71 + 301 - 11 - 37. Ben USD 202 + 17 and RMB -407 - 19 + 43.
                XCTAssertEqual(ledger.balances, [ada.id: .init(usd: 324, rmb: 13), ben.id: .init(usd: 219, rmb: -383)])
                XCTAssertEqual(ledger.activities(for: ben).map(\.amountMinor).sorted(), [-407, 43, 202])
                XCTAssertEqual(ledger.activities(for: ada).map(\.amountMinor).sorted(), [-37, 71, 301])
            } else {
                XCTAssertEqual(ledger.balances, [ada.id: .init(usd: 71, rmb: 0)])
            }
        }

        // Force failure on image two after the first file has reached disk.
        do {
            let ledger = try MoveFixture.reopen(at: journal)
            let images = ledger.history.moveImages
            let obstacle = images.location(PendingMovePhoto(photos[1]))
            try files.createDirectory(at: obstacle, withIntermediateDirectories: true)
            let plan = try MovePlan.make(input, into: ledger.currentSnapshot)
            XCTAssertThrowsError(try ledger.commitMove(plan, defaults: defaults))
            XCTAssertEqual(images.read(PendingMovePhoto(photos[0])), photos[0].originalImageJPEG)
            try files.removeItem(at: obstacle)
        }
        let prefix = try Data(contentsOf: journal)
        do {
            let ledger = try MoveFixture.reopen(at: journal)
            check(ledger, moved: false)
            XCTAssertEqual(ledger.history.steps.map(\.origin), [.start, .phone, .phone])
            let plan = try MovePlan.make(input, into: ledger.currentSnapshot)
            XCTAssertEqual(plan.comparisons.map(\.before), [.init(usd: 253, rmb: 13), .init(usd: 219, rmb: -383)])
            XCTAssertNotNil(try ledger.commitMove(plan, defaults: defaults))
        }
        // Recreate the durable boundary between primary save and history append.
        try prefix.write(to: journal, options: .atomic)
        for origin in [HistoryOrigin.missed, .migration] {
            do {
                let ledger = try MoveFixture.reopen(at: journal)
                check(ledger, moved: true)
                let step = try XCTUnwrap(ledger.history.steps.last)
                XCTAssertEqual(step.origin, origin)
                let retry = try MovePlan.make(input, into: ledger.currentSnapshot)
                XCTAssertNil(try ledger.commitMove(retry, defaults: defaults))
                XCTAssertEqual(ledger.history.steps.last?.id, step.id)
                check(ledger, moved: true)
                try ledger.restoreHistory(ledger.historyPlan(step, wholeBook: false))
            }
            let ledger = try MoveFixture.reopen(at: journal)
            check(ledger, moved: false)
            XCTAssertEqual(ledger.history.steps.last?.origin, .rollback)
            let plan = try MovePlan.make(input, into: ledger.currentSnapshot)
            XCTAssertNotNil(try ledger.commitMove(plan, defaults: defaults))
        }
        let reloaded = try MoveFixture.reopen(at: journal)
        check(reloaded, moved: true)
        XCTAssertEqual(reloaded.history.steps.map(\.origin), [.start, .phone, .phone, .missed, .rollback, .migration, .rollback, .migration])
        XCTAssertEqual(reloaded.currentSnapshot.retiredFishIDs, [])
    }

    @MainActor func testSameMonthlyChargeAcrossDateLineIsBilledOnce() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let journal = root.appending(path: "history")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var west = Calendar(identifier: .gregorian)
        west.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let iso = ISO8601DateFormatter()
        let start = try XCTUnwrap(iso.date(from: "2025-12-01T09:00:00Z"))
        let eastNoon = try XCTUnwrap(iso.date(from: "2026-01-01T12:00:00+14:00"))
        let westNoon = try XCTUnwrap(iso.date(from: "2026-01-01T12:00:00-08:00"))
        let payer: Person, local: FishGraph
        do {
            let ledger = try MoveFixture.reopen(at: journal)
            payer = try XCTUnwrap(ledger.addPerson(name: "Sam"))
            let rule = RecurringBill(id: UUID(), displayName: "Rent", currency: .usd, payerPersonId: payer.id,
                category: .home, amountMinor: 907, schedule: .monthly(every: 1, anchorDay: 1), startDate: start,
                endDate: nil, isPaused: false, lastGeneratedOccurrence: start, note: nil, createdAt: start)
            XCTAssertTrue(ledger.upsertRecurringBill(rule, generatingThrough: westNoon, calendar: west))
            let ticket = try XCTUnwrap(ledger.receipts.first)
            local = FishGraph(receipt: ticket, receiptItems: ledger.receiptItems, itemShares: ledger.itemShares)
            XCTAssertEqual(ledger.balances, [payer.id: .init(usd: -907, rmb: 0)])
            XCTAssertEqual(ticket.date, westNoon)

            // Same rule and January installment, independently generated at UTC+14.
            var source = LedgerSnapshot(selfPerson: ledger.selfPerson, people: [payer], balanceBasis: [:],
                settlements: [], receipts: [], receiptItems: [], itemShares: [], recurringBills: [rule])
            source.recurringBills[0].lastGeneratedOccurrence = eastNoon
            var east = Calendar(identifier: .gregorian)
            east.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati"))
            let rent = RecurringBillMaterializer.materialize(bill: rule, occurrence: eastNoon, amountMinor: 907,
                selfPerson: source.selfPerson, people: source.people, calendar: east)
            HistorySamples.insert(FishGraph(receipt: rent.receipt, receiptItems: rent.items,
                                            itemShares: rent.shares), into: &source)
            var raw = try MoveFixture.object(source)
            var rules = try XCTUnwrap(raw["recurringBills"] as? [[String: Any]])
            rules[0]["timeZoneIdentifier"] = east.timeZone.identifier
            raw["recurringBills"] = rules
            let input = try MovePackage.read(JSONSerialization.data(withJSONObject: raw))
            let plan = try MovePlan.make(input, into: ledger.currentSnapshot)
            XCTAssertEqual(plan.comparisons.first?.after, .init(usd: -907, rmb: 0))
            try ledger.commitMove(plan, defaults: defaults)
        }
        let ledger = try MoveFixture.reopen(at: journal)
        XCTAssertEqual(ledger.generateDueRecurringBills(now: westNoon, calendar: west), 0)
        XCTAssertEqual(ledger.receipts, [local.receipt])
        XCTAssertEqual(ledger.receiptItems, local.receiptItems)
        XCTAssertEqual(ledger.itemShares, local.itemShares)
        XCTAssertEqual(ledger.balances, [payer.id: .init(usd: -907, rmb: 0)])
    }
}

extension LedgerMoveTests {
    @MainActor private func withPeriodBook(
        _ run: @MainActor (URL, UserDefaults, Calendar) throws -> Void
    ) throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        try run(root.appending(path: "history"), defaults, utc)
    }

    @MainActor private func periodSource(_ book: LedgerViewModel, journal: URL) -> LedgerViewModel {
        let store = CountingLedgerStateStore()
        store.savedSnapshot = book.currentSnapshot
        return LedgerViewModel(storage: store, history: LedgerHistory(file: journal.appendingPathExtension("source")))
    }

    @MainActor private func periodPackage(_ source: LedgerViewModel, calendar: Calendar) throws -> Data {
        var raw = try MoveFixture.object(source.currentSnapshot)
        var rules = try XCTUnwrap(raw["recurringBills"] as? [[String: Any]])
        let index = try XCTUnwrap(rules.indices.first)
        rules[index]["timeZoneIdentifier"] = calendar.timeZone.identifier
        raw["recurringBills"] = rules
        return try JSONSerialization.data(withJSONObject: raw)
    }

    @MainActor func testResumeAfterMoveKeepsImportedFixedPeriodPaidOnce() throws {
        try checkResumedTransfer(reclassified: false)
        try checkResumedTransfer(reclassified: true)
    }

    @MainActor private func checkResumedTransfer(reclassified: Bool) throws {
        try withPeriodBook { journal, defaults, utc in
            let iso = ISO8601DateFormatter()
            let dec = try XCTUnwrap(iso.date(from: "2025-12-01T12:00:00Z"))
            let jan = try XCTUnwrap(iso.date(from: "2026-01-01T12:00:00Z"))
            let now = try XCTUnwrap(iso.date(from: "2026-01-02T12:00:00Z"))
            let feb = try XCTUnwrap(iso.date(from: "2026-02-01T12:00:00Z"))
            let payer: Person
            do {
                let local = try MoveFixture.reopen(at: journal)
                payer = try XCTUnwrap(local.addPerson(name: "Sam"))
                let rule = RecurringBill(id: UUID(), displayName: "Rent", currency: .usd, payerPersonId: payer.id,
                    category: .home, amountMinor: 907, schedule: .monthly(every: 1, anchorDay: 1), startDate: dec,
                    endDate: nil, isPaused: false, lastGeneratedOccurrence: nil, note: nil, createdAt: dec)
                XCTAssertTrue(local.upsertRecurringBill(rule, generatingThrough: dec, calendar: utc))
                XCTAssertEqual(local.receipts.map(\.date), [dec])
                let source = periodSource(local, journal: journal)
                var paused = try XCTUnwrap(local.recurringBills.first)
                paused.isPaused = true
                if reclassified { paused.category = .groceries }
                XCTAssertTrue(local.upsertRecurringBill(paused, generatingThrough: now, calendar: utc))
                XCTAssertEqual(local.recurringBills.first?.lastGeneratedOccurrence, dec)
                XCTAssertEqual(local.balances, [payer.id: .init(usd: -907, rmb: 0)])
                XCTAssertEqual(source.generateDueRecurringBills(now: now, calendar: utc), 1)
                XCTAssertEqual(source.receipts.map(\.date).sorted(), [dec, jan])
                let input = try MovePackage.read(periodPackage(source, calendar: utc))
                let plan = try MovePlan.make(input, into: local.currentSnapshot)
                try local.commitMove(plan, defaults: defaults)
            }

            let book = try MoveFixture.reopen(at: journal)
            XCTAssertEqual(book.recurringBills.count, 1)
            var resumed = try XCTUnwrap(book.recurringBills.first)
            XCTAssertTrue(resumed.isPaused)
            XCTAssertEqual(resumed.category, reclassified ? .groceries : .home)
            XCTAssertEqual(resumed.lastGeneratedOccurrence, jan)
            XCTAssertEqual(book.receipts.map(\.date).sorted(), [dec, jan])
            XCTAssertEqual(book.balances, [payer.id: .init(usd: -1814, rmb: 0)])
            resumed.isPaused = false
            XCTAssertTrue(book.upsertRecurringBill(resumed, generatingThrough: now, calendar: utc))
            XCTAssertEqual(book.generateDueRecurringBills(now: now, calendar: utc), 0)
            XCTAssertEqual(book.receipts.map(\.date).sorted(), [dec, jan])
            XCTAssertEqual(book.receipts.map(\.rawTotalMinor), [907, 907])
            XCTAssertEqual(book.balances, [payer.id: .init(usd: -1814, rmb: 0)])
            XCTAssertTrue(book.pendingRecurringAmountEntries.isEmpty)
            XCTAssertEqual(book.generateDueRecurringBills(now: feb, calendar: utc), 1)
            XCTAssertEqual(book.receipts.map(\.date).sorted(), [dec, jan, feb])
            XCTAssertEqual(book.balances, [payer.id: .init(usd: -2721, rmb: 0)])
        }
    }

    @MainActor func testReplayAfterMidnightEditKeepsOffAnchorFirstAmountFilled() throws {
        try checkEditedTransfer(reclassified: false)
        try checkEditedTransfer(reclassified: true)
    }

    @MainActor private func checkEditedTransfer(reclassified: Bool) throws {
        try withPeriodBook { journal, defaults, utc in
            let iso = ISO8601DateFormatter()
            let noon = try XCTUnwrap(iso.date(from: "2026-01-15T12:00:00Z"))
            let midnight = try XCTUnwrap(iso.date(from: "2026-01-15T00:00:00Z"))
            let feb = try XCTUnwrap(iso.date(from: "2026-02-01T12:00:00Z"))
            let payer: Person
            let package: Data
            do {
                let local = try MoveFixture.reopen(at: journal)
                payer = try XCTUnwrap(local.addPerson(name: "Alex"))
                let source = periodSource(local, journal: journal)
                let rule = RecurringBill(id: UUID(), displayName: "Water", currency: .usd, payerPersonId: payer.id,
                    category: .home, amountMinor: nil, schedule: .monthly(every: 1, anchorDay: 1), startDate: noon,
                    endDate: nil, isPaused: false, lastGeneratedOccurrence: nil, note: nil, createdAt: noon)
                XCTAssertTrue(source.upsertRecurringBill(rule, generatingThrough: noon, calendar: utc))
                XCTAssertEqual(source.pendingRecurringAmountEntries.map(\.occurrence), [noon])
                package = try periodPackage(source, calendar: utc)
                let plan = try MovePlan.make(MovePackage.read(package), into: local.currentSnapshot)
                try local.commitMove(plan, defaults: defaults)
            }
            let editedID: UUID
            do {
                let local = try MoveFixture.reopen(at: journal)
                XCTAssertEqual(local.pendingRecurringAmountEntries.map(\.occurrence), [noon])
                XCTAssertTrue(local.receipts.isEmpty)
                let entry = try XCTUnwrap(local.pendingRecurringAmountEntries.first)
                XCTAssertTrue(local.fillPendingRecurringAmount(entryId: entry.id, amountMinor: 907))
                var ticket = try XCTUnwrap(local.receipts.first)
                editedID = ticket.id
                if reclassified {
                    var updated = try XCTUnwrap(local.recurringBills.first)
                    updated.category = .groceries
                    XCTAssertTrue(local.upsertRecurringBill(updated, generatingThrough: noon, calendar: utc))
                }
                XCTAssertEqual(ticket.date, noon)
                XCTAssertEqual(ticket.source, .recurring)
                var item = try XCTUnwrap(local.receiptItems.first)
                item.name = "Cold water"
                ticket.date = midnight
                XCTAssertTrue(local.updateReceipt(ticket, items: [item], shares: local.itemShares))
                XCTAssertEqual(local.receipts.first?.date, midnight)
                XCTAssertTrue(local.pendingRecurringAmountEntries.isEmpty)
                XCTAssertEqual(local.balances, [payer.id: .init(usd: -907, rmb: 0)])
                let replay = try MovePlan.make(MovePackage.read(package), into: local.currentSnapshot)
                XCTAssertTrue(replay.result.pendingRecurringAmountEntries.isEmpty)
                try local.commitMove(replay, defaults: defaults)
            }

            let book = try MoveFixture.reopen(at: journal)
            XCTAssertEqual(book.recurringBills.count, 1)
            XCTAssertEqual(book.recurringBills.first?.lastGeneratedOccurrence, noon)
            XCTAssertTrue(book.pendingRecurringAmountEntries.isEmpty)
            XCTAssertEqual(book.generateDueRecurringBills(now: noon, calendar: utc), 0)
            XCTAssertTrue(book.pendingRecurringAmountEntries.isEmpty)
            XCTAssertEqual(book.receipts.map(\.id), [editedID])
            XCTAssertEqual(book.receipts.first?.source, .recurring)
            XCTAssertEqual(book.receipts.first?.date, midnight)
            XCTAssertEqual(book.receipts.first?.rawTotalMinor, 907)
            XCTAssertEqual(book.receiptItems.map(\.name), ["Cold water"])
            XCTAssertEqual(book.balances, [payer.id: .init(usd: -907, rmb: 0)])
            XCTAssertEqual(book.generateDueRecurringBills(now: feb, calendar: utc), 1)
            XCTAssertEqual(book.pendingRecurringAmountEntries.map(\.occurrence), [feb])
            XCTAssertEqual(book.balances, [payer.id: .init(usd: -907, rmb: 0)])
        }
    }
}

extension LedgerMoveTests {
    private func rentCalendar(_ zone: String) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    private func rentNoon(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
    }

    private func monthlyRent(_ payer: UUID, start: Date, anchor: Int) -> RecurringBill {
        RecurringBill(id: UUID(), displayName: "Rent", currency: .usd, payerPersonId: payer,
            category: .home, amountMinor: 907, schedule: .monthly(every: 1, anchorDay: anchor),
            startDate: start, endDate: nil, isPaused: false, lastGeneratedOccurrence: nil,
            note: nil, createdAt: start)
    }

    @MainActor private func moveRent(_ source: LedgerViewModel, calendar: Calendar,
                                     into local: LedgerViewModel, replay: Bool = false) throws {
        let input = try MovePackage.read(periodPackage(source, calendar: calendar))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let plan = try MovePlan.make(input, into: local.currentSnapshot)
        XCTAssertEqual(plan.added.count, replay ? 0 : source.receipts.count)
        try local.commitMove(plan, defaults: defaults)
    }

    @MainActor private func checkRent(_ ledger: LedgerViewModel, payer: UUID, dates: [Date],
                                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(ledger.people.map(\.id), [payer], file: file, line: line)
        XCTAssertEqual(ledger.recurringBills.map(\.payerPersonId), [payer], file: file, line: line)
        XCTAssertTrue(ledger.pendingRecurringAmountEntries.isEmpty, file: file, line: line)
        XCTAssertEqual(ledger.receipts.map(\.date).sorted(), dates, file: file, line: line)
        XCTAssertEqual(ledger.receipts.map(\.rawTotalMinor), dates.map { _ in 907 }, file: file, line: line)
        XCTAssertEqual(ledger.balances, [payer: .init(usd: -907 * dates.count, rmb: 0)], file: file, line: line)
    }

    @MainActor func testEmptyMoveFromTokyoDoesNotRepeatDecemberInLosAngeles() throws {
        let tokyo = try rentCalendar("Asia/Tokyo")
        let west = try rentCalendar("America/Los_Angeles")
        let start = try rentNoon(tokyo, 2025, 11, 15)
        let december = try rentNoon(tokyo, 2025, 12, 1)
        let sweep = try rentNoon(west, 2025, 12, 2)
        XCTAssertEqual(west.component(.day, from: december), 30)
        XCTAssertEqual(west.component(.month, from: december), 11)

        let store = Store()
        do {
            let local = LedgerViewModel(storage: store)
            let source = LedgerViewModel(storage: Store())
            let sam = try XCTUnwrap(source.addPerson(name: "Sam"))
            let rent = monthlyRent(sam.id, start: start, anchor: 1)
            XCTAssertTrue(source.upsertRecurringBill(rent, generatingThrough: december, calendar: tokyo))
            checkRent(source, payer: sam.id, dates: [start, december])
            XCTAssertEqual(source.recurringBills.first?.lastGeneratedOccurrence, december)
            try moveRent(source, calendar: tokyo, into: local)
        }

        let reopened = LedgerViewModel(storage: store)
        let payer = try XCTUnwrap(reopened.people.first?.id)
        checkRent(reopened, payer: payer, dates: [start, december])
        XCTAssertEqual(reopened.generateDueRecurringBills(now: sweep, calendar: west), 0)
        checkRent(reopened, payer: payer, dates: [start, december])
        let january = try rentNoon(west, 2026, 1, 1)
        XCTAssertEqual(reopened.generateDueRecurringBills(now: january, calendar: west), 1)
        checkRent(reopened, payer: payer, dates: [start, december, january])
    }

    @MainActor func testDeletedRentReceiptDoesNotSuppressImportedJanuaryInstallment() throws {
        let utc = try rentCalendar("UTC")
        let december = try rentNoon(utc, 2025, 12, 15)
        let due = try rentNoon(utc, 2026, 1, 15)
        let oldDate = try rentNoon(utc, 2026, 1, 20)
        let sweep = try rentNoon(utc, 2026, 1, 21)
        let store = Store()
        let payer: UUID
        do {
            let local = LedgerViewModel(storage: store)
            payer = try XCTUnwrap(local.addPerson(name: "Sam")).id
            let sourceStore = Store()
            sourceStore.saved = local.currentSnapshot
            let source = LedgerViewModel(storage: sourceStore)

            let old = monthlyRent(payer, start: oldDate, anchor: 20)
            XCTAssertTrue(local.upsertRecurringBill(old, generatingThrough: oldDate, calendar: utc))
            XCTAssertTrue(local.deleteRecurringBill(id: old.id))
            XCTAssertTrue(local.recurringBills.isEmpty)
            XCTAssertEqual(local.receipts.map(\.date), [oldDate])

            let incoming = monthlyRent(payer, start: december, anchor: 15)
            XCTAssertNotEqual(old.id, incoming.id)
            XCTAssertTrue(source.upsertRecurringBill(incoming, generatingThrough: december, calendar: utc))
            checkRent(source, payer: payer, dates: [december])
            XCTAssertEqual(source.recurringBills.first?.lastGeneratedOccurrence, december)
            try moveRent(source, calendar: utc, into: local)
            let once = local.currentSnapshot
            try moveRent(source, calendar: utc, into: local, replay: true)
            XCTAssertEqual(local.currentSnapshot.recurringBills, once.recurringBills)
        }

        let reopened = LedgerViewModel(storage: store)
        checkRent(reopened, payer: payer, dates: [december, oldDate])
        XCTAssertEqual(reopened.recurringBills.first?.lastGeneratedOccurrence, december)
        XCTAssertEqual(reopened.generateDueRecurringBills(now: sweep, calendar: utc), 1)
        checkRent(reopened, payer: payer, dates: [december, due, oldDate])
        let again = LedgerViewModel(storage: store)
        XCTAssertEqual(again.generateDueRecurringBills(now: sweep, calendar: utc), 0)
        checkRent(again, payer: payer, dates: [december, due, oldDate])
    }
}

extension LedgerMoveTests {
    @MainActor func testHonoluluJanuary31FirstRentKeepsFebruary1AfterEmptyMove() throws {
        let hawaii = try rentCalendar("Pacific/Honolulu")
        try checkFirstRentMove(from: hawaii, to: hawaii, day: 31, hour: 9, interim: nil)
    }

    @MainActor func testTokyoEveningFirstRentDoesNotRepeatInLosAngelesAfterEmptyMove() throws {
        let tokyo = try rentCalendar("Asia/Tokyo")
        let west = try rentCalendar("America/Los_Angeles")
        let interim = try rentNoon(west, 2026, 1, 16)
        try checkFirstRentMove(from: tokyo, to: west, day: 15, hour: 20, interim: interim)
    }

    @MainActor private func checkFirstRentMove(from origin: Calendar, to destination: Calendar,
                                               day: Int, hour: Int, interim: Date?) throws {
        let start = try XCTUnwrap(origin.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour)))
        let first = try rentNoon(origin, 2026, 1, day)
        let next = try rentNoon(destination, 2026, 2, 1)
        XCTAssertNotEqual(day, 1)
        XCTAssertNotEqual(first, start)
        if interim != nil {
            XCTAssertEqual(destination.component(.day, from: first), 14)
            XCTAssertEqual(destination.component(.day, from: start), 15)
        }

        try withPeriodBook { journal, defaults, _ in
            let payer: UUID
            do {
                let source = LedgerViewModel(storage: Store(), history: LedgerHistory(file: journal.appendingPathExtension("source")))
                let sam = try XCTUnwrap(source.addPerson(name: "Sam"))
                let rule = monthlyRent(sam.id, start: start, anchor: 1)
                XCTAssertTrue(source.upsertRecurringBill(rule, generatingThrough: max(start, first), calendar: origin))
                checkRent(source, payer: sam.id, dates: [first])
                XCTAssertEqual(source.recurringBills.first?.startDate, start)
                XCTAssertEqual(source.recurringBills.first?.lastGeneratedOccurrence, first)
                XCTAssertEqual(source.receipts.first?.source, .recurring)

                let local = try MoveFixture.reopen(at: journal)
                XCTAssertTrue(local.people.isEmpty)
                XCTAssertTrue(local.receipts.isEmpty)
                XCTAssertTrue(local.recurringBills.isEmpty)
                let input = try MovePackage.read(periodPackage(source, calendar: origin))
                let plan = try MovePlan.make(input, into: local.currentSnapshot)
                XCTAssertEqual(plan.added.count, 1)
                try local.commitMove(plan, defaults: defaults)
                payer = try XCTUnwrap(local.people.first { $0.name == "Sam" }?.id)
                checkRent(local, payer: payer, dates: [first])

                // Control: only the January snapshot was moved.
                let originalNext = try rentNoon(origin, 2026, 2, 1)
                XCTAssertEqual(source.generateDueRecurringBills(now: originalNext, calendar: origin), 1)
                checkRent(source, payer: sam.id, dates: [first, originalNext])
            }

            do {
                let book = try MoveFixture.reopen(at: journal)
                checkRent(book, payer: payer, dates: [first])
                if let interim {
                    XCTAssertEqual(book.generateDueRecurringBills(now: interim, calendar: destination), 0)
                    checkRent(book, payer: payer, dates: [first])
                }
                XCTAssertEqual(book.generateDueRecurringBills(now: next, calendar: destination), 1)
                checkRent(book, payer: payer, dates: [first, next])
                XCTAssertEqual(book.recurringBills.first?.lastGeneratedOccurrence, next)
            }

            let again = try MoveFixture.reopen(at: journal)
            checkRent(again, payer: payer, dates: [first, next])
            XCTAssertEqual(again.generateDueRecurringBills(now: next, calendar: destination), 0)
            checkRent(again, payer: payer, dates: [first, next])
        }
    }
}
