import XCTest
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
        let people = ["小草", "白云", "小河", "小山", "青草", "蓝天", "花朵", "树叶", "水滴"].prefix(full ? 9 : 2).map { person($0) }
        var old = LedgerSnapshot(selfPerson: me, people: people, balanceBasis: [people[0].id: .init(usd: 70, rmb: -44)],
            settlements: [], receipts: [], receiptItems: [], itemShares: [])
        for i in 0..<(full ? 106 : 3) {
            add(i, to: &old, rows: full ? (i < 33 ? 6 : 5) : 1, delta: i < 3 ? [2, -6, 10][i] : 0)
        }
        guard full else { return old }
        for i in 0..<10 {
            old.settlements.append(.init(id: UUID(), fromPersonId: people[i % 9].id, toPersonId: me.id, currency: .usd,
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
        XCTAssertEqual(plan.comparisons.count, 9)
        XCTAssertTrue(plan.comparisons.allSatisfy { $0.before == $0.after })
        try ledger.commitMove(plan, defaults: defaults)
        let loaded = LedgerViewModel(storage: store)
        XCTAssertEqual(loaded.currentSnapshot, plan.result)
        XCTAssertEqual(loaded.selfPerson, me)
        XCTAssertEqual(loaded.people.count, 9)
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
        try ledger.commitMove(chosen)
        try ledger.undoMove(chosen)
        XCTAssertEqual(ledger.currentSnapshot, conflict.base)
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
