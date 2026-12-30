import CryptoKit
import Foundation
import Observation
import ReceiptSplitterCore

enum HistoryOrigin: String, Codable {
    case start, phone, fish, recurring, migration, rollback, missed, restart

    var label: String {
        switch self {
        case .start: "起点"
        case .phone: "手机上改的"
        case .fish: "微信里说的"
        case .recurring: "定期账单"
        case .migration: "搬家和导入"
        case .rollback: "回退"
        case .missed, .restart: "补记"
        }
    }
}

struct HistoryStep: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let origin: HistoryOrigin
    let title: String
    let search: String
    let receipts: Set<UUID>
    let pantryOnly: Bool
    let checkpoint: Bool

    var moment: String {
        AppDateFormat.monthDay(date) + " " + date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

enum HistoryProblem: String, LocalizedError {
    case damaged = "这段记录读不出来，账本没有改动。"
    case stale = "账本刚有变化，请重新查看再确认。"
    case busy = "正在和电脑交接，等一会儿再试。"
    case locked = "现在只能查看，不能回退。"
    case dependency = "后面的账还用着这个成员或定期账单，不能单独撤掉。"
    case invalid = "回退后付款人或分摊对不上，账本没有改动。"
    case save = "没能确认保存成功，请重新打开账本核对。"
    case same = "账本已经是这个样子了。"

    var errorDescription: String? { rawValue }
}

// Positions belong to each side separately. A deletion shifts later rows but
// doesn't make them changes. Only real permutations need additional positions.
private struct HistoryRows<T: Codable & Identifiable & Equatable>: Codable where T.ID == UUID {
    struct Row: Codable {
        let index: Int
        let value: T
    }
    let old: [Row]
    let new: [Row]

    // The editor moves a replaced graph to the end of the line/share arrays.
    // Moving across other receipts must never make those receipts undo targets.
    let oldOrder: [UUID]?
    let newOrder: [UUID]?

    static func differences(_ a: [T], _ b: [T]) -> Set<UUID> {
        if a == b { return [] }
        let left = Dictionary(a.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var keys = Set(left.keys)
        for value in b {
            if left[value.id] == value { keys.remove(value.id) }
            else { keys.insert(value.id) }
        }
        return keys
    }

    init(_ a: [T], _ b: [T], including selected: Set<UUID>? = nil) {
        let keys = selected ?? Self.differences(a, b)
        func part(_ values: [T]) -> [Row] {
            guard !keys.isEmpty else { return [] }
            return values.enumerated().compactMap { keys.contains($1.id) ? Row(index: $0, value: $1) : nil }
        }
        old = part(a)
        new = part(b)
        if a == b || a.lazy.map(\.id).filter({ !keys.contains($0) })
            .elementsEqual(b.lazy.map(\.id).filter { !keys.contains($0) }) {
            oldOrder = nil
            newOrder = nil
        } else {
            oldOrder = a.map(\.id)
            newOrder = b.map(\.id)
        }
    }

    var ids: Set<UUID> { Set(old.map(\.value.id)).union(new.map(\.value.id)) }
    var empty: Bool { old.isEmpty && new.isEmpty }

    func apply(_ values: inout [T], reverse: Bool, removing extra: Set<UUID> = []) {
        let order = reverse ? oldOrder : newOrder
        guard !empty || !extra.isEmpty || order != nil else { return }
        let removed = ids.union(extra)
        values.removeAll { removed.contains($0.id) }
        for row in reverse ? old : new {
            values.insert(row.value, at: min(row.index, values.count))
        }
        if let order {
            let byID = Dictionary(values.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var ordered = order.compactMap { byID[$0] }.makeIterator()
            let keys = Set(order)
            for i in values.indices where keys.contains(values[i].id) {
                if let value = ordered.next() { values[i] = value }
            }
        }
    }
}

private struct HistoryValue<Value: Codable & Equatable>: Codable {
    let before: Value?
    let after: Value?

    init?(_ a: Value?, _ b: Value?) {
        guard a != b else { return nil }
        before = a
        after = b
    }

    func apply(_ value: inout Value?, reverse: Bool) { value = reverse ? before : after }
}

private struct HistoryMap<Value: Codable & Equatable>: Codable {
    let before: [String: Value]
    let after: [String: Value]
    let hadValue: Bool
    let hasValue: Bool

    init(_ a: [String: Value]?, _ b: [String: Value]?) {
        before = (a ?? [:]).filter { b?[$0.key] != $0.value }
        after = (b ?? [:]).filter { a?[$0.key] != $0.value }
        hadValue = a != nil
        hasValue = b != nil
    }

    func applying(to value: [String: Value]?, reverse: Bool) -> [String: Value]? {
        var map = value ?? [:]
        for key in before.keys { map[key] = nil }
        for key in after.keys { map[key] = nil }
        map.merge(reverse ? before : after) { _, entry in entry }
        return map.isEmpty && !(reverse ? hadValue : hasValue) ? nil : map
    }
}

private struct HistoryIDs: Codable {
    private struct Key: Identifiable, Equatable, Codable { let id: UUID }
    private let rows: HistoryRows<Key>
    let hadValue: Bool
    let hasValue: Bool

    init?(_ a: [UUID]?, _ b: [UUID]?) {
        guard a != b else { return nil }
        rows = .init((a ?? []).map(Key.init), (b ?? []).map(Key.init))
        hadValue = a != nil
        hasValue = b != nil
    }

    var ids: Set<UUID> { rows.ids }

    func applying(to value: [UUID]?, reverse: Bool) -> [UUID]? {
        var list = (value ?? []).map(Key.init)
        rows.apply(&list, reverse: reverse)
        return list.isEmpty && !(reverse ? hadValue : hasValue) ? nil : list.map(\.id)
    }
}

// A later manual receipt consumes one pending photo and adds its own handled
// key. Undoing the import must preserve that key and the new receipt.
private struct MoveDelta: Codable {
    let hadValue: Bool
    let hasValue: Bool
    let pending: HistoryRows<PendingMovePhoto>
    let handled: HistoryIDs?
    let fingerprints: HistoryMap<String>
    let people: HistoryMap<UUID>
    let openings: HistoryMap<CurrencyBalanceTotals>
    let profileSources: HistoryMap<[String: String]>
    let categories: HistoryMap<[String: String]>
    let translations: HistoryMap<[String: String]>
    let currency: HistoryValue<Currency>?
    let projection: HistoryValue<UUID>?

    init?(_ a: MoveHistory?, _ b: MoveHistory?) {
        guard a != b else { return nil }
        hadValue = a != nil
        hasValue = b != nil
        pending = .init(a?.pending ?? [], b?.pending ?? [])
        handled = HistoryIDs(a?.handled, b?.handled)
        fingerprints = .init(a?.fingerprints, b?.fingerprints)
        people = .init(a?.people, b?.people)
        openings = .init(a?.openings, b?.openings)
        profileSources = .init(a?.profileSources, b?.profileSources)
        categories = .init(a?.extras.merchantCategories, b?.extras.merchantCategories)
        translations = .init(a?.extras.translations, b?.extras.translations)
        currency = .init(a?.extras.defaultCurrency, b?.extras.defaultCurrency)
        projection = .init(a?.projectionID, b?.projectionID)
    }

    var photoIDs: Set<UUID> { pending.ids.union(handled?.ids ?? []) }

    func apply(_ value: inout MoveHistory?, reverse: Bool) {
        var result = value ?? MoveHistory()
        pending.apply(&result.pending, reverse: reverse)
        if let handled { result.handled = handled.applying(to: result.handled, reverse: reverse) ?? [] }
        result.fingerprints = fingerprints.applying(to: result.fingerprints, reverse: reverse) ?? [:]
        result.people = people.applying(to: result.people, reverse: reverse) ?? [:]
        result.openings = openings.applying(to: result.openings, reverse: reverse) ?? [:]
        result.profileSources = profileSources.applying(to: result.profileSources, reverse: reverse) ?? [:]
        result.extras.merchantCategories = categories.applying(to: result.extras.merchantCategories, reverse: reverse)
        result.extras.translations = translations.applying(to: result.extras.translations, reverse: reverse)
        currency?.apply(&result.extras.defaultCurrency, reverse: reverse)
        projection?.apply(&result.projectionID, reverse: reverse)
        value = result == MoveHistory() && !(reverse ? hadValue : hasValue) ? nil : result
    }
}

private struct HistoryDelta: Codable {
    let owner: HistoryRows<Person>
    let people: HistoryRows<Person>
    let receipts: HistoryRows<Receipt>
    let items: HistoryRows<ReceiptItem>
    let shares: HistoryRows<ItemShare>
    let payments: HistoryRows<Settlement>
    let rules: HistoryRows<RecurringBill>
    let pending: HistoryRows<PendingRecurringAmountEntry>
    let profiles: HistoryRows<PantryProfile>
    let stock: HistoryRows<PantryStockRecord>
    let openingOld: [UUID: CurrencyBalanceTotals]
    let openingNew: [UUID: CurrencyBalanceTotals]
    let retired: Set<UUID>
    let revived: Set<UUID>
    let hasRetired: Bool
    let retirement: HistoryIDs?
    let excluded: HistoryIDs?
    let move: MoveDelta?

    init(_ a: LedgerSnapshot, _ b: LedgerSnapshot) {
        owner = .init([a.selfPerson], [b.selfPerson])
        people = .init(a.people, b.people)
        payments = .init(a.settlements, b.settlements)
        rules = .init(a.recurringBills, b.recurringBills)
        pending = .init(a.pendingRecurringAmountEntries, b.pendingRecurringAmountEntries)
        profiles = .init(a.pantryProfiles, b.pantryProfiles)
        stock = .init(a.pantryStockRecords, b.pantryStockRecords)
        openingOld = a.balanceBasis.filter { b.balanceBasis[$0.key] != $0.value }
        openingNew = b.balanceBasis.filter { a.balanceBasis[$0.key] != $0.value }
        let before = Set(a.retiredFishIDs ?? [])
        let after = Set(b.retiredFishIDs ?? [])
        retired = after.subtracting(before)
        revived = before.subtracting(after)
        hasRetired = b.retiredFishIDs != nil
        retirement = HistoryIDs(a.retiredFishIDs, b.retiredFishIDs)
        excluded = HistoryIDs(a.excludedPantryReceiptItemIDs, b.excludedPantryReceiptItemIDs)
        move = MoveDelta(a.moveHistory, b.moveHistory)

        // A share-only edit is a change to the entire receipt graph, including
        // the original global order of all three arrays.
        var tickets = HistoryRows.differences(a.receipts, b.receipts)
        let lines = HistoryRows.differences(a.receiptItems, b.receiptItems)
        let splits = HistoryRows.differences(a.itemShares, b.itemShares)
        var touched = lines
        if !splits.isEmpty {
            for book in [a, b] {
                for split in book.itemShares where splits.contains(split.id) { touched.insert(split.receiptItemId) }
            }
        }
        if !a.receiptItems.lazy.map(\.id).elementsEqual(b.receiptItems.lazy.map(\.id)) {
            let old = Dictionary(grouping: a.receiptItems, by: \.receiptId)
            for (id, lines) in Dictionary(grouping: b.receiptItems, by: \.receiptId)
                where old[id]?.map(\.id) != lines.map(\.id) { tickets.insert(id) }
        }
        if !a.itemShares.lazy.map(\.id).elementsEqual(b.itemShares.lazy.map(\.id)) {
            let old = Dictionary(grouping: a.itemShares, by: \.receiptItemId)
            for (id, rows) in Dictionary(grouping: b.itemShares, by: \.receiptItemId)
                where old[id]?.map(\.id) != rows.map(\.id) { touched.insert(id) }
        }
        if !touched.isEmpty {
            for book in [a, b] {
                for row in book.receiptItems where touched.contains(row.id) { tickets.insert(row.receiptId) }
            }
        }
        receipts = .init(a.receipts, b.receipts, including: tickets)
        var lineIDs = lines
        var splitIDs = splits
        if !tickets.isEmpty {
            for book in [a, b] {
                for row in book.receiptItems where tickets.contains(row.receiptId) { lineIDs.insert(row.id) }
            }
            for book in [a, b] {
                for split in book.itemShares where lineIDs.contains(split.receiptItemId) { splitIDs.insert(split.id) }
            }
        }
        items = .init(a.receiptItems, b.receiptItems, including: lineIDs)
        shares = .init(a.itemShares, b.itemShares, including: splitIDs)
    }

    func apply(to book: inout LedgerSnapshot, reverse: Bool = false) {
        if let me = (reverse ? owner.old : owner.new).first { book.selfPerson = me.value }
        people.apply(&book.people, reverse: reverse)
        payments.apply(&book.settlements, reverse: reverse)
        rules.apply(&book.recurringBills, reverse: reverse)
        pending.apply(&book.pendingRecurringAmountEntries, reverse: reverse)
        profiles.apply(&book.pantryProfiles, reverse: reverse)
        stock.apply(&book.pantryStockRecords, reverse: reverse)
        for id in openingOld.keys { book.balanceBasis[id] = nil }
        for id in openingNew.keys { book.balanceBasis[id] = nil }
        book.balanceBasis.merge(reverse ? openingOld : openingNew) { _, value in value }

        let tickets = receipts.ids
        var lines = Set<UUID>()
        var splits = Set<UUID>()
        if reverse && !tickets.isEmpty {
            // Later edits may have replaced every item and share ID.
            lines = Set(book.receiptItems.filter { tickets.contains($0.receiptId) }.map(\.id))
            splits = Set(book.itemShares.filter { lines.contains($0.receiptItemId) }.map(\.id))
        }
        receipts.apply(&book.receipts, reverse: reverse)
        items.apply(&book.receiptItems, reverse: reverse, removing: lines)
        shares.apply(&book.itemShares, reverse: reverse, removing: splits)
        move?.apply(&book.moveHistory, reverse: reverse)
        if let excluded {
            book.excludedPantryReceiptItemIDs = excluded.applying(to: book.excludedPantryReceiptItemIDs, reverse: reverse)
        }
        if let retirement {
            book.retiredFishIDs = retirement.applying(to: book.retiredFishIDs, reverse: reverse)
        } else if !reverse && (!retired.isEmpty || !revived.isEmpty || hasRetired != (book.retiredFishIDs != nil)) {
            // v1 frames written before migration support.
            let ids = Set(book.retiredFishIDs ?? []).union(retired).subtracting(revived)
            book.retiredFishIDs = hasRetired ? ids.sorted { $0.uuidString < $1.uuidString } : nil
        }
    }

    func overlaps(_ other: Self) -> Bool {
        if let move, let later = other.move, !move.photoIDs.isDisjoint(with: later.photoIDs) { return true }
        if let excluded, let later = other.excluded, !excluded.ids.isDisjoint(with: later.ids) { return true }
        return !receipts.ids.isDisjoint(with: other.receipts.ids) ||
        !payments.ids.isDisjoint(with: other.payments.ids) ||
        !people.ids.isDisjoint(with: other.people.ids) ||
        !rules.ids.isDisjoint(with: other.rules.ids) ||
        !pending.ids.isDisjoint(with: other.pending.ids) ||
        !profiles.ids.isDisjoint(with: other.profiles.ids) ||
        !stock.ids.isDisjoint(with: other.stock.ids) ||
        (!owner.empty && !other.owner.empty) ||
        !Set(openingOld.keys).union(openingNew.keys).isDisjoint(with: Set(other.openingOld.keys).union(other.openingNew.keys))
    }

    var pantryOnly: Bool {
        move == nil && (!profiles.empty || !stock.empty || excluded != nil) && receipts.empty && payments.empty && people.empty && owner.empty &&
        rules.empty && pending.empty && openingOld.isEmpty && openingNew.isEmpty
    }
}

private extension HistoryDelta {
    func headline(_ a: LedgerSnapshot, _ b: LedgerSnapshot) -> String {
        if receipts.ids.count > 1 {
            return receipts.old.isEmpty ? "一次记了 \(receipts.new.count) 笔" : "一次变动了 \(receipts.ids.count) 笔账"
        }
        let left = receipts.old.first?.value
        let right = receipts.new.first?.value
        if let receipt = right ?? left {
            let name = receipt.merchantName.shopTitle
            if let left, let right {
                var changes = [String]()
                if left.historyAmount != right.historyAmount { changes.append("\(left.historyAmount) → \(right.historyAmount)") }
                if shares.old.map(\.value) != shares.new.map(\.value) { changes.append("分摊改了") }
                if left.date != right.date { changes.append("日期改了") }
                if left.merchantName != right.merchantName { changes.append("店名改了") }
                if left.payerPersonId != right.payerPersonId { changes.append("付款人改了") }
                if left.category != right.category { changes.append("分类改了") }
                if items.old.map(\.value) != items.new.map(\.value) { changes.append("条目改了") }
                if left.taxMinor != right.taxMinor { changes.append("税费改了") }
                if left.tipMinor != right.tipMinor { changes.append("小费改了") }
                if left.discountMinor != right.discountMinor { changes.append("优惠改了") }
                let suffix = changes.count > 1 ? "等 \(changes.count) 处" : ""
                return "\(name)：\(changes.first ?? "小票资料改了")\(suffix)"
            }
            return "\(left == nil ? "记了" : "删了") \(name) \(receipt.historyAmount)"
        }
        if let payment = payments.new.first?.value ?? payments.old.first?.value {
            let book = payments.new.isEmpty ? a : b
            let friend = payment.fromPersonId == book.selfPerson.id ? payment.toPersonId : payment.fromPersonId
            let action = payments.new.isEmpty ? "删了结清" : "和\(book.historyName(friend))结清"
            return "\(action) \(Money(minorUnits: payment.amountMinor, currency: payment.currency).displayString)"
        }
        if let person = people.new.first?.value ?? people.old.first?.value {
            let verb = people.old.isEmpty ? "加了" : people.new.isEmpty ? "删了" : "改了"
            return "\(verb)成员 \(person.name)"
        }
        if !owner.empty { return "改了自己的资料" }
        if let rule = rules.new.first?.value ?? rules.old.first?.value {
            return "\(rules.new.isEmpty ? "删了" : "更新了")定期账单 \(rule.displayName)"
        }
        if !pending.empty { return "更新了待填金额" }
        if let item = profiles.new.first?.value ?? profiles.old.first?.value {
            return "更新了商品档案 \(item.displayName)"
        }
        if !stock.empty { return "更新了冰箱" }
        if !openingOld.isEmpty || !openingNew.isEmpty { return "更新了期初余额" }
        return "调整了账本顺序"
    }

    func keywords(_ a: LedgerSnapshot, _ b: LedgerSnapshot) -> String {
        var ids = people.ids.union(openingOld.keys).union(openingNew.keys)
        for row in receipts.old + receipts.new { ids.insert(row.value.payerPersonId) }
        for row in shares.old + shares.new { ids.insert(row.value.personId) }
        for row in payments.old + payments.new {
            ids.insert(row.value.fromPersonId)
            ids.insert(row.value.toPersonId)
        }
        for row in rules.old + rules.new { ids.insert(row.value.payerPersonId) }
        let names = (a.people + b.people + [a.selfPerson, b.selfPerson]).filter { ids.contains($0.id) }.map(\.name)
        return Set(names + (receipts.old + receipts.new).map(\.value.merchantName)).sorted().joined(separator: " ")
    }
}

extension Receipt {
    var historyAmount: String { Money(minorUnits: rawTotalMinor, currency: currency).displayString }
}

extension LedgerSnapshot {
    func historyName(_ id: UUID) -> String {
        id == selfPerson.id ? selfPerson.name : people.first { $0.id == id }?.name ?? "已移除成员"
    }

    var fishKeys: Set<UUID> { Set(receipts.map(\.id)).union(settlements.map(\.id)) }
}

struct HistoryComparison {
    let before: LedgerSnapshot
    let after: LedgerSnapshot
}

struct HistoryPlan: Identifiable {
    let id = UUID()
    let step: HistoryStep
    let wholeBook: Bool
    let conflict: Bool
    let changes: HistoryComparison
    var title: String { wholeBook ? "回到 \(step.moment)" : "撤掉：\(step.title)" }
}

// Each frame is independently verifiable. Only its small searchable header
// stays in memory. The body holds one reversible delta and every 50th book.
@Observable
final class LedgerHistory {
    private struct Body: Codable {
        let delta: HistoryDelta?
        let checkpoint: LedgerSnapshot?
    }

    private struct Frame {
        let range: Range<Int>
        let bodyStart: Int
    }

    private(set) var steps: [HistoryStep] = []
    private(set) var warning: String?
    @ObservationIgnored private var frames: [Frame] = []
    @ObservationIgnored private var memory = Data()
    @ObservationIgnored private var needsRecovery = false
    private let file: URL?
    let moveImages: MoveImages

    init(file: URL? = nil) {
        self.file = file
        let root = file?.deletingLastPathComponent() ?? URL.temporaryDirectory.appending(path: UUID().uuidString)
        moveImages = MoveImages(directory: root.appending(path: "PendingMoveImages"))
    }

    static func local() -> LedgerHistory {
        LedgerHistory(file: URL.applicationSupportDirectory.appending(path: "LedgerHistory-v1.log"))
    }

    func open(_ current: LedgerSnapshot?) {
        do {
            try load(current)
        } catch {
            markFailure()
        }
    }

    private func markFailure() {
        needsRecovery = true
        warning = "有一步没记清，账本仍可用。下次打开会再核对。"
    }

    private func load(_ current: LedgerSnapshot?) throws {
        var data = memory
        var exists = false
        if let file {
            do {
                data = try Data(contentsOf: file, options: .mappedIfSafe)
                exists = true
            } catch CocoaError.fileReadNoSuchFile {
                data = Data()
            }
        }
        steps.removeAll()
        frames.removeAll()
        warning = nil
        needsRecovery = false
        var cursor = 0
        let decoder = JSONDecoder()
        while cursor + 40 <= data.count {
            let (length, header) = data.withUnsafeBytes { raw in
                (Int(UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: cursor, as: UInt32.self))),
                 Int(UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: cursor + 4, as: UInt32.self))))
            }
            let end = cursor + length
            let bodyStart = cursor + 8 + header
            guard end <= data.count, bodyStart < end - 32,
                  SHA256.hash(data: data[cursor..<(end - 32)]).elementsEqual(data[(end - 32)..<end]),
                  let step = try? decoder.decode(HistoryStep.self, from: data[(cursor + 8)..<bodyStart]) else { break }
            steps.append(step)
            frames.append(Frame(range: cursor..<end, bodyStart: bodyStart))
            cursor = end
        }
        let broken = cursor != data.count || (exists && data.isEmpty)
        if broken || steps.contains(where: { $0.origin == .restart }) { warnAboutDamage() }
        guard let current else { return }
        if broken, let file, cursor < data.count {
            // Keep the verified prefix in place even if there is no room to
            // archive the damaged suffix. Never require a second full ledger.
            try? data.suffix(from: cursor).write(to: file.appendingPathExtension(UUID().uuidString),
                                                options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(cursor))
        }
        if steps.isEmpty {
            try append(nil, current, origin: broken ? .restart : .start, title: "从这里开始记录")
        } else {
            let prior = try snapshot(at: steps.count - 1)
            if prior != current || broken {
                try append(prior, current, origin: broken ? .restart : .missed, title: "有一步当时没记清")
            }
        }
        if broken { warnAboutDamage() }
    }

    private func warnAboutDamage() {
        let start = steps.first.map { "从\($0.moment)起的完整记录可用。" } ?? "暂时没有可读的记录。"
        warning = "部分记录损坏，账本不受影响。\(start)补记前可能少了几步。"
    }

    // Exercise the actual persisted representation in schema coverage tests.
    static func roundTrip(_ a: LedgerSnapshot, _ b: LedgerSnapshot) throws -> (LedgerSnapshot, LedgerSnapshot) {
        let delta = try JSONDecoder().decode(HistoryDelta.self, from: JSONEncoder().encode(HistoryDelta(a, b)))
        var forward = a
        delta.apply(to: &forward)
        var reverse = b
        delta.apply(to: &reverse, reverse: true)
        return (forward, reverse)
    }

    func record(from a: LedgerSnapshot, to b: LedgerSnapshot, origin: HistoryOrigin,
                title: String? = nil, date: Date = .now) {
        guard a != b else { return }
        do {
            if needsRecovery || steps.isEmpty { try load(a) }
            try append(a, b, origin: origin, title: title, date: date)
        } catch {
            markFailure()
        }
    }

    private func append(_ a: LedgerSnapshot?, _ b: LedgerSnapshot, origin: HistoryOrigin,
                        title: String?, date: Date = .now) throws {
        let checkpoint = steps.count.isMultiple(of: 50) || origin == .restart
        let delta = a.map { HistoryDelta($0, b) }
        let step = HistoryStep(id: UUID(), date: date, origin: origin,
                               title: title ?? delta?.headline(a ?? b, b) ?? "从这里开始记录",
                               search: delta?.keywords(a ?? b, b) ?? "",
                               receipts: delta?.receipts.ids ?? [], pantryOnly: delta?.pantryOnly ?? false,
                               checkpoint: checkpoint)
        let encoder = JSONEncoder()
        let header = try encoder.encode(step)
        var body = try encoder.encode(Body(delta: delta, checkpoint: checkpoint ? b : nil))
        if checkpoint { body = try (body as NSData).compressed(using: .lzfse) as Data }
        let size = 40 + header.count + body.count
        guard size <= UInt32.max else { throw HistoryProblem.damaged }
        var data = Data()
        withUnsafeBytes(of: UInt32(size).bigEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(header.count).bigEndian) { data.append(contentsOf: $0) }
        data.append(header)
        data.append(body)
        data.append(contentsOf: SHA256.hash(data: data))
        let start = frames.last?.range.upperBound ?? 0
        if let file {
            if start == 0 {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                guard try handle.seekToEnd() == start else { throw HistoryProblem.stale }
                try handle.write(contentsOf: data)
            }
        } else {
            memory.append(data)
        }
        frames.append(Frame(range: start..<(start + size), bodyStart: start + 8 + header.count))
        steps.append(step)
    }

    private func read(_ index: Int) throws -> Body {
        let frame = frames[index]
        let data: Data
        if let file {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(frame.range.lowerBound))
            data = try handle.read(upToCount: frame.range.count) ?? Data()
        } else {
            data = memory.subdata(in: frame.range)
        }
        guard data.count == frame.range.count,
              SHA256.hash(data: data.dropLast(32)).elementsEqual(data.suffix(32)) else { throw HistoryProblem.damaged }
        var body = data.subdata(in: (frame.bodyStart - frame.range.lowerBound)..<(data.count - 32))
        if steps[index].checkpoint { body = try (body as NSData).decompressed(using: .lzfse) as Data }
        return try JSONDecoder().decode(Body.self, from: body)
    }

    private func snapshot(at index: Int) throws -> LedgerSnapshot {
        guard let start = steps[...index].lastIndex(where: \.checkpoint),
              var book = try read(start).checkpoint else { throw HistoryProblem.damaged }
        for i in (start + 1)..<(index + 1) {
            guard let delta = try read(i).delta else { throw HistoryProblem.damaged }
            delta.apply(to: &book)
        }
        return book
    }

    func comparison(_ step: HistoryStep) throws -> HistoryComparison {
        guard let index = steps.firstIndex(where: { $0.id == step.id }) else { throw HistoryProblem.damaged }
        if index == 0 {
            let first = try snapshot(at: index)
            return HistoryComparison(before: first, after: first)
        }
        let prior = try snapshot(at: index - 1)
        var result = prior
        guard let delta = try read(index).delta else { throw HistoryProblem.damaged }
        delta.apply(to: &result)
        return HistoryComparison(before: prior, after: result)
    }

    func plan(_ step: HistoryStep, wholeBook: Bool, current: LedgerSnapshot) throws -> HistoryPlan {
        let change = try comparison(step)
        var candidate = change.after
        var conflict = false
        if !wholeBook {
            let delta = HistoryDelta(change.before, change.after)
            conflict = delta.overlaps(HistoryDelta(change.after, current))
            candidate = current
            let tickets = delta.receipts.ids
            let otherLines = Set(current.receiptItems.filter { !tickets.contains($0.receiptId) }.map(\.id))
            guard otherLines.isDisjoint(with: delta.items.ids),
                  !current.itemShares.contains(where: {
                      otherLines.contains($0.receiptItemId) && delta.shares.ids.contains($0.id)
                  }) else { throw HistoryProblem.invalid }
            delta.apply(to: &candidate, reverse: true)
            try repairDependencies(&candidate, from: change.before,
                                   retained: step.origin == .migration ? current.people : [])
        }

        // The visible book travels in time. Delivery safeguards must include
        // every removed key, even one that didn't exist at the chosen instant.
        let hidden = Set(current.retiredFishIDs ?? []).union(current.fishKeys).subtracting(candidate.fishKeys)
        candidate.retiredFishIDs = hidden.sorted { $0.uuidString < $1.uuidString }
        var normalized = current
        normalized.retiredFishIDs = current.retiredFishIDs ?? []
        guard candidate != normalized else { throw HistoryProblem.same }
        do {
            // A saved book may contain totals awaiting review. Do not apply
            // stricter import or wire rules when restoring it locally.
            try LedgerBackup.validateReferences(candidate)
            guard try LedgerSnapshot.decodeStored(JSONEncoder().encode(candidate)) == candidate
            else { throw HistoryProblem.invalid }
        } catch {
            throw HistoryProblem.invalid
        }
        return HistoryPlan(step: step, wholeBook: wholeBook, conflict: conflict,
                           changes: HistoryComparison(before: current, after: candidate))
    }

    private func repairDependencies(_ book: inout LedgerSnapshot, from prior: LedgerSnapshot, retained: [Person]) throws {
        let rules = Set(book.recurringBills.map(\.id))
        for id in Set(book.pendingRecurringAmountEntries.map(\.billId)).subtracting(rules) {
            guard let rule = prior.recurringBills.first(where: { $0.id == id }) else { throw HistoryProblem.dependency }
            book.recurringBills.append(rule)
        }
        var needed = Set(book.receipts.map(\.payerPersonId))
        needed.formUnion(book.itemShares.map(\.personId))
        needed.formUnion(book.settlements.map(\.fromPersonId))
        needed.formUnion(book.settlements.map(\.toPersonId))
        needed.formUnion(book.recurringBills.map(\.payerPersonId))
        needed.formUnion(book.balanceBasis.keys)
        needed.subtract(book.people.map(\.id))
        needed.remove(book.selfPerson.id)
        for id in needed {
            guard let person = (prior.people + retained).first(where: { $0.id == id }) else { throw HistoryProblem.dependency }
            book.people.append(person)
            if book.balanceBasis[id] == nil { book.balanceBasis[id] = prior.balanceBasis[id] }
        }
    }
}

extension HistoryComparison {
    var receiptIDs: Set<UUID> { HistoryDelta(before, after).receipts.ids }
}
