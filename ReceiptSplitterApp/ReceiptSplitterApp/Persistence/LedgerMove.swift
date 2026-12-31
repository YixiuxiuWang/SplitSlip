import CryptoKit
import Foundation
import ReceiptSplitterCore

extension LedgerBackup {
    static func totalDifference(_ receipt: Receipt, _ rows: [ReceiptItem]) -> Int? {
        let range = 0...maxFishInteger
        guard [receipt.rawTotalMinor, receipt.taxMinor, receipt.tipMinor, receipt.discountMinor]
            .allSatisfy(range.contains) else { return nil }
        var total = receipt.taxMinor + receipt.tipMinor - receipt.discountMinor
        for row in rows where !isReceiptAdjustmentItem(row) {
            guard range.contains(row.amountMinor), total <= maxFishInteger - row.amountMinor else { return nil }
            total += row.amountMinor
        }
        return range.contains(total) ? total - receipt.rawTotalMinor : nil
    }

    static func canRound(_ receipt: Receipt, _ difference: Int) -> Bool {
        abs(difference) <= 10 || (receipt.desktopRevision == nil && abs(difference) <= min(100, receipt.rawTotalMinor / 100))
    }

    static func mismatches(_ book: LedgerSnapshot) -> [(receipt: Receipt, difference: Int)] {
        let rows = Dictionary(grouping: book.receiptItems, by: \.receiptId)
        return book.receipts.compactMap { receipt in
            guard let delta = totalDifference(receipt, rows[receipt.id, default: []]),
                  delta != 0, !canRound(receipt, delta) else { return nil }
            return (receipt, delta)
        }
    }
}

struct MoveProblem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct MovePhoto: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let merchantName: String
    let dateISO8601: String
    let currency: Currency
    let totalMinor: Int
    let originalImageJPEG: Data
}

// Only this reference enters the primary ledger and history checkpoints.
struct PendingMovePhoto: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let merchantName: String
    let dateISO8601: String
    let currency: Currency
    let totalMinor: Int
    let sha256: String

    init(_ photo: MovePhoto) {
        id = photo.id
        merchantName = photo.merchantName
        dateISO8601 = photo.dateISO8601
        currency = photo.currency
        totalMinor = photo.totalMinor
        sha256 = MoveImages.digest(photo.originalImageJPEG)
    }
}

struct MoveImages: Sendable {
    let directory: URL

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func location(_ photo: PendingMovePhoto) -> URL {
        directory.appending(path: photo.id.uuidString + "-" + photo.sha256 + ".jpg")
    }

    func read(_ photo: PendingMovePhoto) -> Data? {
        guard photo.sha256.utf8.count == 64, photo.sha256.allSatisfy(\.isHexDigit),
              let bytes = try? Data(contentsOf: location(photo)), Self.digest(bytes) == photo.sha256 else { return nil }
        return bytes
    }

    func prepare(_ photos: [MovePhoto]) throws {
        guard !photos.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for image in photos {
                let ref = PendingMovePhoto(image)
                if read(ref) == nil { try image.originalImageJPEG.write(to: location(ref), options: .atomic) }
                guard read(ref) == image.originalImageJPEG else { throw FishDraftIssue.invalid }
            }
        } catch {
            throw MoveProblem("没能保存待记小票的图片，账本没变，请检查可用空间。")
        }
    }
}

// Persist the cache additions with the ledger. If the process stops after committing
// the blob, the next launch can finish projecting them into UserDefaults.
struct MoveExtras: Codable, Equatable, Sendable {
    typealias Entries = [String: [String: String]]
    var merchantCategories: Entries?
    var translations: Entries?
    var defaultCurrency: Currency?

    static let categoriesKey = "merchantCategoryMemory.v1"
    static let namesKey = "receiptItemTranslationCache.v3"
    static let currencyKey = "receipt-splitter.settings.default-currency"

    func install(in defaults: UserDefaults) {
        for (key, values) in [(Self.categoriesKey, merchantCategories), (Self.namesKey, translations)] {
            guard let values else { continue }
            let existing = defaults.dictionary(forKey: key) ?? [:]
            var entries = existing
            for (name, entry) in values where entries[name] == nil { entries[name] = entry }
            if entries.count != existing.count { defaults.set(entries, forKey: key) }
        }
        if let defaultCurrency, defaults.object(forKey: Self.currencyKey) == nil {
            defaults.set(defaultCurrency.rawValue, forKey: Self.currencyKey)
        }
    }
}

struct MoveHistory: Codable, Equatable, Sendable {
    var fingerprints = [String: String]()
    var people = [String: UUID]()
    // The current pantry UI has a single source per profile. Retain the finer
    // legacy distinctions locally, keyed by profile UUID, for future edits.
    var profileSources = [String: [String: String]]()
    var openings = [String: CurrencyBalanceTotals]()
    var pending = [PendingMovePhoto]()
    var handled = [UUID]()
    var extras = MoveExtras()
    var projectionID: UUID?

    func project(to defaults: UserDefaults) {
        let key = "xiaoyu.move.installed"
        guard let id = projectionID?.uuidString, defaults.string(forKey: key) != id else { return }
        extras.install(in: defaults)
        defaults.set(id, forKey: key)
    }
}

struct MovePackage: Sendable {
    var old: LedgerSnapshot
    var photos: [MovePhoto] = []
    var extras = MoveExtras()
    var ignored = [String]()
    var recurringZones = [String]()
    var profileSources = [String: [String: String]]()

    private typealias Object = [String: Any]
    private struct Envelope: Decodable {
        let version: Int
        let receipts: [MovePhoto]?
    }

    static func read(_ data: Data) throws -> Self {
        do { return try parse(data) }
        catch let problem as MoveProblem { throw problem }
        catch let error as DecodingError {
            var field = ""
            switch error {
            case .keyNotFound(let key, _): field = key.stringValue
            case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c):
                field = c.codingPath.map(\.stringValue).joined(separator: ".")
            @unknown default: break
            }
            throw MoveProblem("账本里的「\(field)」读不出来，请重新导出。")
        } catch { throw MoveProblem("文件不完整或账目有误，请从旧 App 重新导出账本。") }
    }

    private static func parse(_ data: Data) throws -> Self {
        // Only omit null object members. Null array elements must still fail,
        // as must missing required fields when the typed snapshot is decoded.
        func omittingNulls(_ raw: Any) -> Any {
            if let fields = raw as? Object {
                return fields.filter { !($0.value is NSNull) }.mapValues(omittingNulls)
            }
            if let array = raw as? [Any] { return array.map(omittingNulls) }
            return raw
        }
        guard let root = omittingNulls(try JSONSerialization.jsonObject(with: data)) as? Object else {
            throw MoveProblem("请选择导出的账本或搬家包。")
        }
        var body = root
        var ignored = Set<String>()
        var extras = MoveExtras()
        var photos = [MovePhoto]()
        let decoder = JSONDecoder()
        if let format = root["format"] as? String {
            let package = format == "xiaoyu.move"
            guard package || format == LedgerBackupEnvelope.currentFormat,
                  let inner = root["snapshot"] as? Object else { throw MoveProblem("这不是小鱼能读的账本。") }
            guard (try? decoder.decode(Int.self, from: JSONSerialization.data(
                withJSONObject: root["version"] ?? NSNull(), options: .fragmentsAllowed))) == 1 else {
                throw MoveProblem("这个版本的文件还不能搬，请用第 1 版。")
            }
            body = inner
            var keys = ["format", "version", "snapshot", "exportedAt"]
            if package {
                keys += ["createdAt", "receipts", "merchantCategories", "translations", "defaultCurrency"]
                photos = try decoder.decode(Envelope.self, from: data).receipts ?? []
                extras = try decoder.decode(MoveExtras.self, from: data)
                guard Set(photos.map(\.id)).count == photos.count,
                      photos.allSatisfy({ !$0.originalImageJPEG.isEmpty && (0...LedgerBackup.maxFishInteger).contains($0.totalMinor) })
                else { throw MoveProblem("待记的小票不完整或重复，请检查搬家包。") }
            }
            ignored.formUnion(root.keys.filter { !keys.contains($0) })
        }
        guard body["selfPerson"] != nil, body["receipts"] != nil else {
            throw MoveProblem("找不到旧账，请选导出的账本。")
        }
        // Never trust another installation's deletion history or import baselines.
        if body.removeValue(forKey: "moveHistory") != nil { ignored.insert("moveHistory") }
        var profileSources = [String: [String: String]]()
        if var profiles = body["pantryProfiles"] as? [Object] {
            for i in profiles.indices {
                guard let id = profiles[i]["id"] as? String else { continue }
                for key in ["unitGramsSource", "gramsPerMilliliterSource", "nutritionSource"] {
                    if let source = profiles[i][key] as? String {
                        profileSources[id, default: [:]][key] = source
                        profiles[i].removeValue(forKey: key)
                    }
                }
            }
            body["pantryProfiles"] = profiles
        }
        var zones = Set<String>()
        if var bills = body["recurringBills"] as? [Object] {
            for i in bills.indices {
                guard let raw = bills[i].removeValue(forKey: "timeZoneIdentifier") else { continue }
                guard let name = raw as? String, TimeZone(identifier: name) != nil else {
                    throw MoveProblem("每月账单的时区读不出来，请检查搬家包。")
                }
                zones.insert(name)
            }
            body["recurringBills"] = bills
        }
        let snapshot = try decoder.decode(LedgerSnapshot.self, from: JSONSerialization.data(withJSONObject: body))
        let canonical = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? Object ?? [:]

        func clean(_ raw: Any, _ expected: Any, _ path: String, _ loose: Bool) throws -> Any {
            if var fields = raw as? Object, let reference = expected as? Object {
                for (key, value) in fields {
                    let label = path.isEmpty ? key : "\(path).\(key)"
                    guard let known = reference[key] else {
                        guard loose || path.isEmpty else { throw MoveProblem("账目里有不认识的栏目「\(label)」，先不搬。") }
                        fields.removeValue(forKey: key)
                        ignored.insert(label)
                        continue
                    }
                    fields[key] = try clean(value, known, label, loose || ["pantryProfiles", "pantryStockRecords"].contains(key))
                }
                return fields
            }
            if let values = raw as? [Any], let reference = expected as? [Any], values.count == reference.count {
                return try zip(values, reference).map { try clean($0, $1, path, loose) }
            }
            return raw
        }
        try snapshot.checkFields(in: clean(body, canonical, "", false))
        try LedgerBackup.validateMove(snapshot)
        return Self(old: snapshot, photos: photos, extras: extras, ignored: ignored.sorted(),
                    recurringZones: zones.sorted(), profileSources: profileSources)
    }
}

struct MovePlan: Sendable {
    struct Comparison: Identifiable, Sendable {
        let person: Person
        let match: Person?
        let before: CurrencyBalanceTotals
        let after: CurrencyBalanceTotals
        var id: UUID { person.id }
    }

    let base: LedgerSnapshot
    var result: LedgerSnapshot
    var images = [MovePhoto]()
    var title: String {
        var parts: [String] = []
        if !added.isEmpty { parts.append("从旧 App 搬来 \(added.count) 笔") }
        if !updated.isEmpty { parts.append("更新了 \(updated.count) 笔") }
        return parts.isEmpty ? "从旧 App 搬来账本资料" : parts.joined(separator: "，")
    }
    var added = [Receipt]()
    var updated = [Receipt]()
    var existing = [Receipt]()
    var conflicts = [Receipt]()
    var deleted = [Receipt]()
    var possible = [Receipt]()
    var comparisons = [Comparison]()
    var notices = [String]()
    var count: Int { added.count + updated.count }

    static func balances(_ book: LedgerSnapshot) -> [UUID: CurrencyBalanceTotals] {
        var initial = LedgerCalculator.receiptBalances(receipts: book.receipts, receiptItems: book.receiptItems,
            itemShares: book.itemShares, people: [book.selfPerson] + book.people, selfPersonId: book.selfPerson.id)
        for (id, value) in book.balanceBasis {
            for currency in Currency.allCases {
                initial.append(.init(personId: id, currency: currency, netMinor: value.amount(for: currency)))
            }
        }
        return CurrencyBalanceTotals.from(balances: LedgerCalculator.applySettlements(initial: initial,
            settlements: book.settlements, selfPersonId: book.selfPerson.id))
    }

    private static func fingerprint(_ graph: FishGraph) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Data(SHA256.hash(data: try encoder.encode(graph))).base64EncodedString()
    }

    static func make(_ package: MovePackage, into base: LedgerSnapshot, include: Set<UUID> = []) throws -> Self {
        let old = package.old
        var plan = Self(base: base, result: base)
        for zone in package.recurringZones where zone != TimeZone.current.identifier {
            plan.notices.append("每月账单原来按\(zone)时区算，现在按手机的时区算")
        }
        if !package.ignored.isEmpty {
            let labels = package.ignored.map { key in
                switch key {
                case "eggPurchasePreferences", "eggPurchaseConfirmations": return "鸡蛋购买偏好和确认记录"
                default: return key
                }
            }
            plan.notices.append("略过了不影响金额的栏目：" + Set(labels).sorted().joined(separator: "、"))
        }
        var book = base
        var history = base.moveHistory ?? MoveHistory()
        let retired = Set(base.retiredFishIDs ?? [])
        var ids = [old.selfPerson.id: base.selfPerson.id]
        func name(_ person: Person) -> String { person.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        let localIDs = Set(base.people.map(\.id))
        let incomingNames = Dictionary(grouping: old.people, by: name)
        let localNames = Dictionary(grouping: base.people, by: name)
        var reserved = Set<UUID>()
        for person in old.people {
            guard person.id != base.selfPerson.id else { throw MoveProblem("朋友的编号和「我」相同，请先核对。") }
            if localIDs.contains(person.id) {
                ids[person.id] = person.id
                reserved.insert(person.id)
            }
        }
        // Reserve every known identity before considering any name. Never use
        // a friend appended by this import as a match for another incoming ID.
        for person in old.people where ids[person.id] == nil {
            if let prior = history.people[person.id.uuidString], localIDs.contains(prior),
               reserved.insert(prior).inserted {
                ids[person.id] = prior
            }
        }
        let known = Set(ids.keys.filter { $0 != old.selfPerson.id })
        var warned = Set<String>()
        for person in old.people where ids[person.id] == nil {
            let key = name(person)
            let candidates = localNames[key] ?? []
            if !key.isEmpty, incomingNames[key]?.count == 1, candidates.count == 1,
               let match = candidates.first, reserved.insert(match.id).inserted {
                ids[person.id] = match.id
                history.people[person.id.uuidString] = match.id
            } else {
                if !key.isEmpty, ((incomingNames[key]?.count ?? 0) > 1 || !candidates.isEmpty),
                   warned.insert(key).inserted {
                    plan.notices.append("有两位都叫\(key)，没有合在一起")
                }
                book.people.append(person)
                ids[person.id] = person.id
            }
        }
        func mapped(_ id: UUID) throws -> UUID {
            guard let target = ids[id] else { throw MoveProblem("有一位朋友不在名单里，请先核对。") }
            return target
        }
        for (id, amount) in old.balanceBasis where history.openings[id.uuidString] == nil {
            let target = try mapped(id)
            let local = book.balanceBasis[target] ?? .zero
            if (id == target || known.contains(id)), base.balanceBasis[target] == amount { continue }
            book.balanceBasis[target] = .init(usd: local.usd + amount.usd, rmb: local.rmb + amount.rmb)
            history.openings[id.uuidString] = amount
        }
        for var settlement in old.settlements {
            let key = "settlement:" + settlement.id.uuidString
            if retired.contains(settlement.id), history.fingerprints[key] != nil {
                plan.notices.append("已删的结清记录没有搬回。")
                continue
            }
            settlement.fromPersonId = try mapped(settlement.fromPersonId)
            settlement.toPersonId = try mapped(settlement.toPersonId)
            if let local = book.settlements.first(where: { $0.id == settlement.id }) {
                if local != settlement { plan.notices.append("有一笔结清不一样，保留了本机的。") }
            } else {
                book.settlements.append(settlement)
                history.fingerprints[key] = "imported"
            }
        }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        // The scheduler emits local noon. Recover its civil day from the monthly
        // anchor (including short months), not the export zone or the UTC month.
        func scheduledNoon(_ date: Date, _ bill: RecurringBill) -> Date? {
            guard case let .monthly(_, anchor) = bill.schedule,
                  date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 900) == 0 else { return nil }
            let noon = utc.startOfDay(for: date).addingTimeInterval(43_200)
            for shift in [0.0, -86_400, 86_400] {
                let day = noon.addingTimeInterval(shift)
                guard (-43_200.0...50_400.0).contains(day.timeIntervalSince(date)), // UTC−12 … UTC+14
                      let last = utc.range(of: .day, in: .month, for: day)?.last,
                      utc.component(.day, from: day) == min(anchor, last) else { continue }
                return day
            }
            return nil
        }
        func sameOccurrence(_ a: Date, _ b: Date, _ bill: RecurringBill) -> Bool {
            if a == b { return true }
            guard abs(a.timeIntervalSince(b)) <= 26 * 3600 else { return false }
            if let day = scheduledNoon(a, bill), let other = scheduledNoon(b, bill) { return day == other }
            // Editing a legacy ticket can turn the off-anchor first noon into UTC midnight.
            return utc.isDate(a, inSameDayAs: b) && (a == utc.startOfDay(for: a) || b == utc.startOfDay(for: b))
        }
        var rules = [UUID: RecurringBill]()
        for var bill in old.recurringBills {
            bill.payerPersonId = try mapped(bill.payerPersonId)
            if let index = book.recurringBills.firstIndex(where: { $0.id == bill.id }) {
                var local = book.recurringBills[index]
                local.lastGeneratedOccurrence = bill.lastGeneratedOccurrence
                local.createdAt = bill.createdAt
                // Locally edited presentation and pause state do not change the installment.
                local.isPaused = bill.isPaused
                local.category = bill.category
                local.note = bill.note
                if sameOccurrence(local.startDate, bill.startDate, bill) { local.startDate = bill.startDate }
                guard local == bill else { continue }
                if let date = bill.lastGeneratedOccurrence, date > (book.recurringBills[index].lastGeneratedOccurrence ?? .distantPast) {
                    book.recurringBills[index].lastGeneratedOccurrence = date
                }
            } else { book.recurringBills.append(bill) }
            rules[bill.id] = bill
        }
        // Legacy recurring receipts have no billId. Only infer one for an unambiguous bill.
        func billID(_ receipt: Receipt, in bills: [RecurringBill]) -> UUID? {
            guard receipt.source == .recurring else { return nil }
            let matches = bills.filter {
                $0.displayName == receipt.merchantName && $0.currency == receipt.currency &&
                    $0.payerPersonId == receipt.payerPersonId
            }
            return matches.count == 1 ? matches[0].id : nil
        }
        // Independent materializations have different IDs and timestamps, but
        // the same single line and allocation. Keep edits available for review.
        func sameContent(_ graph: FishGraph, as local: Receipt) -> Bool {
            let r = graph.receipt
            guard r.rawTotalMinor == local.rawTotalMinor, r.category == local.category,
                  r.taxMinor == local.taxMinor, r.tipMinor == local.tipMinor, r.discountMinor == local.discountMinor,
                  r.customTip == local.customTip, r.rawOCRLayout == local.rawOCRLayout,
                  r.rawTextLines == local.rawTextLines, r.desktopRevision == local.desktopRevision,
                  let other = FishGraph.read(local.id, in: base),
                  graph.receiptItems.count <= 1, graph.receiptItems.count == other.receiptItems.count,
                  graph.itemShares.count <= 1, graph.itemShares.count == other.itemShares.count else { return false }
            return zip(graph.receiptItems, other.receiptItems).allSatisfy { a, b in
                a.name == b.name && a.quantity == b.quantity && a.amountMinor == b.amountMinor &&
                    a.sourceLineReference == b.sourceLineReference && a.taxMinor == b.taxMinor &&
                    a.crvMinor == b.crvMinor && a.weight == b.weight
            } && zip(graph.itemShares, other.itemShares).allSatisfy { a, b in
                a.personId == b.personId && a.amountMinor == b.amountMinor && a.isManualOverride == b.isManualOverride
            }
        }
        // Resolve ownership before adding rules. A deleted rule may have left
        // receipts whose display name matches a newly imported, unrelated rule.
        var receiptRules = [UUID: UUID]()
        for ticket in base.receipts {
            receiptRules[ticket.id] = billID(ticket, in: base.recurringBills)
        }
        var imported = Set<UUID>()
        let lines = Dictionary(grouping: old.receiptItems, by: \.receiptId)
        let splits = Dictionary(grouping: old.itemShares, by: \.receiptItemId)
        for original in old.receipts {
            var receipt = original
            receipt.payerPersonId = try mapped(original.payerPersonId)
            let id = receipt.id
            let rows = lines[id, default: []]
            let shares = try rows.flatMap { splits[$0.id, default: []] }.map { share in
                var copy = share
                copy.personId = try mapped(share.personId)
                return copy
            }.sorted { $0.id.uuidString < $1.id.uuidString }
            let graph = FishGraph(receipt: receipt, receiptItems: rows, itemShares: shares)
            let rule = billID(original, in: old.recurringBills).flatMap { rules[$0] }
            if let local = FishGraph.read(id, in: base) {
                if local == graph {
                    imported.formUnion(rows.map(\.id))
                    plan.existing.append(receipt)
                    continue
                }
                guard let prior = history.fingerprints[id.uuidString], try fingerprint(local) == prior,
                      receipt.updatedAt >= local.receipt.updatedAt else {
                    plan.conflicts.append(receipt)
                    continue
                }
                plan.updated.append(receipt)
                let previous = Set(local.receiptItems.map(\.id))
                book.receipts.removeAll { $0.id == id }
                book.receiptItems.removeAll { $0.receiptId == id }
                book.itemShares.removeAll { previous.contains($0.receiptItemId) }
            } else if retired.contains(id), history.fingerprints[id.uuidString] != nil {
                plan.deleted.append(receipt)
                continue
            } else {
                let sameDay = base.receipts.filter { utc.isDate($0.date, inSameDayAs: receipt.date) }
                let match = rule.flatMap { bill in
                    base.receipts.first { sameOccurrence($0.date, receipt.date, bill) &&
                        receiptRules[$0.id] == bill.id }
                }
                if let match, match.date == receipt.date || sameContent(graph, as: match) {
                    // Exact timestamps identify the original installment even if it was edited.
                    if match.date == receipt.date && !sameContent(graph, as: match) {
                        plan.notices.append("「\(receipt.merchantName.shopTitle)」同一期的明细不一样，保留了本机的。")
                    }
                    plan.existing.append(receipt)
                    continue
                }
                if match != nil || sameDay.contains(where: { $0.rawTotalMinor == receipt.rawTotalMinor &&
                    $0.currency == receipt.currency && $0.merchantName == receipt.merchantName }) {
                    plan.possible.append(receipt)
                    if !include.contains(id) { continue }
                }
                plan.added.append(receipt)
            }
            receiptRules[id] = rule?.id
            if let bill = rule {
                // A filled occurrence consumes its pending placeholder on this device too.
                book.pendingRecurringAmountEntries.removeAll {
                    $0.billId == bill.id && sameOccurrence($0.occurrence, receipt.date, bill)
                }
            }
            book.receipts.append(receipt)
            book.receiptItems.append(contentsOf: rows)
            book.itemShares.append(contentsOf: shares)
            imported.formUnion(rows.map(\.id))
            history.fingerprints[id.uuidString] = try fingerprint(graph)
        }
        for entry in old.pendingRecurringAmountEntries {
            guard !book.pendingRecurringAmountEntries.contains(where: { $0.id == entry.id }) else { continue }
            if let bill = rules[entry.billId] {
                guard !book.pendingRecurringAmountEntries.contains(where: { $0.billId == bill.id &&
                    sameOccurrence($0.occurrence, entry.occurrence, bill) }),
                    !book.receipts.contains(where: { sameOccurrence($0.date, entry.occurrence, bill) &&
                        receiptRules[$0.id] == bill.id }) else { continue }
            }
            book.pendingRecurringAmountEntries.append(entry)
        }

        // Recover a missing or stale watermark without replacing the local schedule.
        for i in book.recurringBills.indices {
            let bill = book.recurringBills[i]
            guard rules[bill.id] != nil else { continue }
            // Matching a title alone is insufficient on a repeated import. A
            // deleted schedule can leave unrelated receipts with the same name.
            let generated = book.receipts.filter { ticket in
                guard receiptRules[ticket.id] == bill.id else { return false }
                return abs(ticket.date.timeIntervalSince(bill.startDate)) <= 13 * 3600
                    || scheduledNoon(ticket.date, bill) != nil
            }.map(\.date)
            // A filled import may just have removed the later, local placeholder.
            let queued = (book.pendingRecurringAmountEntries + base.pendingRecurringAmountEntries)
                .filter { $0.billId == bill.id }.map(\.occurrence)
            if var latest = (generated + queued + [bill.lastGeneratedOccurrence].compactMap { $0 }).max() {
                // UTC noon still covers this day at UTC−12 even after a later move.
                // Keep legacy start-of-day markers that did not come from the scheduler.
                let noon = scheduledNoon(latest, bill)
                // The first run is on the start day, even if the monthly anchor
                // is tomorrow. Allow a daylight-saving transition around noon.
                if abs(latest.timeIntervalSince(bill.startDate)) <= 13 * 3600,
                   noon.map({ !utc.isDate($0, inSameDayAs: bill.startDate) }) ?? true {
                    latest = max(bill.startDate, latest)
                } else if let noon, latest < noon,
                          latest != bill.startDate || latest != utc.startOfDay(for: noon) {
                    latest = noon
                }
                book.recurringBills[i].lastGeneratedOccurrence = latest
            }
        }
        for profile in old.pantryProfiles where !book.pantryProfiles.contains(where: {
            $0.id == profile.id || $0.strictKey == profile.strictKey
        }) {
            book.pantryProfiles.append(profile)
            history.profileSources[profile.id.uuidString] = package.profileSources[profile.id.uuidString]
        }
        let localItems = Set(base.receiptItems.map(\.id))
        for record in old.pantryStockRecords where (imported.contains(record.receiptItemId) || !localItems.contains(record.receiptItemId))
            && !book.pantryStockRecords.contains(where: { $0.id == record.id || $0.receiptItemId == record.receiptItemId }) {
            book.pantryStockRecords.append(record)
        }
        var excluded = Set(base.excludedPantryReceiptItemIDs ?? [])
        for id in old.excludedPantryReceiptItemIDs ?? [] where (imported.contains(id) || !localItems.contains(id)) && excluded.insert(id).inserted {
            if book.excludedPantryReceiptItemIDs == nil { book.excludedPantryReceiptItemIDs = [] }
            book.excludedPantryReceiptItemIDs?.append(id)
        }
        for photo in package.photos where !history.handled.contains(photo.id) &&
            !history.pending.contains(where: { $0.id == photo.id }) &&
            !book.receipts.contains(where: { $0.id == photo.id }) {
            history.pending.append(PendingMovePhoto(photo))
            plan.images.append(photo)
        }
        let previous = history.extras
        if let names = package.extras.translations {
            history.extras.translations = (previous.translations ?? [:]).merging(names) { local, _ in local }
        }
        if let categories = package.extras.merchantCategories {
            history.extras.merchantCategories = (previous.merchantCategories ?? [:]).merging(categories) { local, _ in local }
        }
        history.extras.defaultCurrency = previous.defaultCurrency ?? package.extras.defaultCurrency
        if history.extras != previous {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let digest = SHA256.hash(data: try encoder.encode(history.extras))
            history.projectionID = digest.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        }
        if history != MoveHistory() { book.moveHistory = history }
        if book != base {
            book.retiredFishIDs = (base.retiredFishIDs ?? []).filter { !book.fishKeys.contains($0) }
        }
        do {
            for receipt in try LedgerBackup.validateMove(book) {
                plan.notices.append("「\(receipt.merchantName.shopTitle)」还有商品没分完，搬来后请先分好再同步。")
            }
            for issue in LedgerBackup.mismatches(book) {
                plan.notices.append("「\(issue.receipt.merchantName.shopTitle)」的总额和明细差 \(abs(issue.difference)) 分，核对后才能同步。")
            }
            // Prove that the combined blob can be opened by the strict primary store
            // before replacing its previous value. This work stays off the UI thread.
            guard try LedgerSnapshot.decodeStored(JSONEncoder().encode(book)) == book
            else { throw LedgerBackupError.unrecognizedFormat }
        } catch {
            throw MoveProblem("合起来的账有重复编号或金额对不上，请核对后再搬。")
        }
        let before = balances(old)
        let after = balances(book)
        for person in old.people {
            let id = try mapped(person.id)
            plan.comparisons.append(.init(person: person, match: base.people.first { $0.id == id },
                before: before[person.id] ?? .zero, after: after[id] ?? .zero))
        }
        plan.result = book
        return plan
    }
}
