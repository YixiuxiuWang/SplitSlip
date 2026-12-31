import Foundation
import Observation
import ReceiptSplitterCore

struct CurrencyBalanceTotals: Codable, Equatable, Sendable {
    var usd: Int
    var rmb: Int

    static let zero = CurrencyBalanceTotals(usd: 0, rmb: 0)

    func amount(for currency: Currency) -> Int {
        switch currency {
        case .usd:
            usd
        case .rmb:
            rmb
        }
    }

    static func from(balances: [PersonCurrencyBalance]) -> [UUID: CurrencyBalanceTotals] {
        var totalsByPersonId: [UUID: CurrencyBalanceTotals] = [:]
        for balance in balances {
            var totals = totalsByPersonId[balance.personId] ?? .zero
            switch balance.currency {
            case .usd:
                totals.usd += balance.netMinor
            case .rmb:
                totals.rmb += balance.netMinor
            }
            totalsByPersonId[balance.personId] = totals
        }
        return totalsByPersonId
    }
}

struct MerchantSpend: Identifiable, Equatable, Sendable {
    let name: String
    let amountMinor: Int

    var id: String { name }
}

struct ItemSpend: Identifiable, Equatable, Sendable {
    let name: String
    let count: Int
    let amountMinor: Int

    var id: String { name }
}

struct CategorySpend: Identifiable, Equatable, Sendable {
    let category: ReceiptCategory
    let amountMinor: Int

    var id: String { category.rawValue }
}

struct LedgerActivity: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case receipt
        case settlement
    }

    let id: UUID
    let kind: Kind
    let title: String
    let subtitle: String
    let currency: Currency
    let amountMinor: Int
    let date: Date
}

/// Expanded view of a single receipt activity: the items the owing side was
/// assigned, plus a single prorated tax/tip/discount line. `netMinor` carries the
/// sign shown on the row (positive = they owe me, negative = I owe them).
struct ReceiptBreakdownDisplay: Equatable, Sendable {
    let owingPersonName: String
    let lineItems: [ResponsibilityLineItem]
    let adjustmentMinor: Int
    let currency: Currency
    let netMinor: Int
}

final class FishEdit {
    let id: UUID
    init(_ id: UUID) { self.id = id }
}

@Observable
final class LedgerViewModel {
    private static let themeColorPalette = AppTheme.personColorPalette

    private(set) var selfPerson: Person
    private var members: [Person]
    var people: [Person] {
        get { members }
        set {
            guard readOnlyReason == nil else { return }
            let retained = Set(newValue.map(\.id))
            guard members.allSatisfy({ retained.contains($0.id) || canDeletePerson(id: $0.id) }) else { return }
            members = newValue
        }
    }
    private(set) var settlements: [Settlement]
    private(set) var receipts: [Receipt]
    private(set) var receiptItems: [ReceiptItem]
    /// 商品档案。见 `PantryProfile`——票面给不出、但同一商品永远不变的那些数。
    private(set) var pantryProfiles: [PantryProfile] = []
    /// 冰箱库存里用户确认过的结局。
    private(set) var pantryStockRecords: [PantryStockRecord] = []
    private(set) var recurringBills: [RecurringBill] = []
    private(set) var pendingRecurringAmountEntries: [PendingRecurringAmountEntry] = []
    private(set) var itemShares: [ItemShare]
    private var balanceBasis: [UUID: CurrencyBalanceTotals]
    private(set) var balances: [UUID: CurrencyBalanceTotals]
    // Each person's sorted activity feed, rebuilt whenever the underlying
    // receipts/settlements/people change. Caching it keeps `activities(for:)`,
    // `activePeople` and `settledPeople` O(1)/O(people) per read instead of
    // recomputing receipt balances for every person on every view refresh.
    private var activitiesByPersonId: [UUID: [LedgerActivity]] = [:]
    // My (self) responsibility in minor units per receipt, cached so the stats
    // screen — which reads it across the summary, 6 trend periods, merchant and
    // category cards on every refresh — doesn't recompute responsibilities for
    // every receipt each time. Rebuilt with the other derived caches.
    private var selfSpendByReceiptId: [UUID: Int] = [:]
    let history: LedgerHistory
    private let storage: LedgerStateStoring?
    var hasPersistentStore: Bool { storage != nil }
    @ObservationIgnored var onFishChange: (@MainActor () -> Void)?
    @ObservationIgnored var beforeBackupImport: (@MainActor () -> Bool)?
    @ObservationIgnored var beforeFishImport: (@MainActor () -> Bool)?
    // The view owns the lease. Closing a window also releases its target.
    let editingFish = NSHashTable<FishEdit>.weakObjects()
    private var recoveringFish = false
    @ObservationIgnored private var attemptedFishWrite: LedgerSnapshot?
    enum ReadOnlyReason: Equatable {
        case preview, unavailable, unverifiedWrite
    }
    private var storeReason: ReadOnlyReason?
    private(set) var readOnlyReason: ReadOnlyReason? {
        get { recoveringFish ? .unverifiedWrite : storeReason }
        set { storeReason = newValue }
    }
    // The disk version can differ from the migrated snapshot shown in the editor.
    // A nil primary authorizes a first write only while the store proves it is empty.
    @ObservationIgnored private var verifiedPrimary: LedgerSnapshot?
    @ObservationIgnored private var lastVerifiedSnapshot: LedgerSnapshot?
    @ObservationIgnored private var retiredFishIDs: [UUID]?
    private(set) var moveHistory: MoveHistory?
    private var excludedPantryReceiptItemIDs: [UUID]?
    var pantryItems: [ReceiptItem] {
        let excluded = Set(excludedPantryReceiptItemIDs ?? [])
        return receiptItems.filter { !excluded.contains($0.id) }
    }

    init(
        selfPerson: Person = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "我",
            themeColorHex: AppTheme.primaryHex,
            isSelf: true,
            createdAt: Date(timeIntervalSince1970: 0)
        ),
        people: [Person]? = nil,
        initialBalances: [UUID: CurrencyBalanceTotals]? = nil,
        settlements: [Settlement] = [],
        receipts: [Receipt] = [],
        receiptItems: [ReceiptItem] = [],
        itemShares: [ItemShare] = [],
        pantryStockRecords: [PantryStockRecord] = [],
        storage: LedgerStateStoring? = nil,
        history: LedgerHistory = LedgerHistory()
    ) {
        self.history = history
        self.storage = storage
        let restoring = people == nil && initialBalances == nil && settlements.isEmpty &&
            receipts.isEmpty && receiptItems.isEmpty && itemShares.isEmpty
        if restoring, let storage, let snapshot = storage.loadSnapshot() {
            let migratedBalanceBasis = Self.migratedBalanceBasis(from: snapshot)
            self.retiredFishIDs = snapshot.retiredFishIDs
            self.excludedPantryReceiptItemIDs = snapshot.excludedPantryReceiptItemIDs
            self.moveHistory = snapshot.moveHistory
            self.selfPerson = snapshot.selfPerson
            self.members = snapshot.people
            self.balanceBasis = migratedBalanceBasis
            self.settlements = snapshot.settlements
            self.receipts = snapshot.receipts
            self.receiptItems = snapshot.receiptItems
            self.itemShares = snapshot.itemShares
            self.pantryProfiles = snapshot.pantryProfiles
            self.pantryStockRecords = snapshot.pantryStockRecords
            self.recurringBills = snapshot.recurringBills
            self.pendingRecurringAmountEntries = snapshot.pendingRecurringAmountEntries
            self.balances = migratedBalanceBasis
            // loadSnapshot can return a legacy preview. Only the primary authorizes edits.
            if storage.persistedFishSnapshot() != snapshot {
                readOnlyReason = .preview
            }
            recalculateBalances()
            if readOnlyReason == nil {
                verifiedPrimary = snapshot
                lastVerifiedSnapshot = currentSnapshot
            }
            history.open(lastVerifiedSnapshot)
            return
        }

        let seededPeople = people ?? (storage == nil ? [
            Person(id: UUID(), name: "Alice", themeColorHex: AppTheme.alexHex, isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
            Person(id: UUID(), name: "Bob", themeColorHex: AppTheme.miaHex, isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        ] : [])

        self.selfPerson = selfPerson
        self.members = seededPeople
        let seededBalances = initialBalances ?? (storage == nil ? Dictionary(uniqueKeysWithValues: seededPeople.map { person in
            (person.id, person.name == "Alice" ? CurrencyBalanceTotals(usd: 4420, rmb: 0) : CurrencyBalanceTotals(usd: 8420, rmb: 0))
        }) : [:])
        self.balanceBasis = seededBalances
        self.settlements = settlements
        self.receipts = receipts
        self.receiptItems = receiptItems
        self.itemShares = itemShares
        self.pantryStockRecords = pantryStockRecords
        self.balances = seededBalances
        recalculateBalances()
        if restoring, let storage, !storage.fishCanStartEmpty() {
            readOnlyReason = .unavailable
        } else if storage != nil {
            lastVerifiedSnapshot = currentSnapshot
        }
        if storage != nil { history.open(lastVerifiedSnapshot) }
    }

    @discardableResult
    func addPerson(name: String, themeColorHex: String? = nil, createdAt: Date = .now) -> Person? {
        guard readOnlyReason == nil else { return nil }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        let person = Person(
            id: UUID(),
            name: trimmedName,
            themeColorHex: themeColorHex ?? nextThemeColorHex(),
            isSelf: false,
            createdAt: createdAt
        )
        people.append(person)
        balanceBasis[person.id] = .zero
        balances[person.id] = .zero
        rebuildActivityCache()
        return saveSnapshot() ? person : nil
    }

    @discardableResult
    func updatePerson(id personId: UUID, name: String, themeColorHex: String) -> Bool {
        guard readOnlyReason == nil else { return false }
        guard let index = people.firstIndex(where: { $0.id == personId }) else { return false }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return false }

        people[index].name = trimmedName
        people[index].themeColorHex = themeColorHex
        rebuildActivityCache()
        return saveSnapshot()
    }

    /// Whether a member can be safely removed: only when nothing in the ledger
    /// references them (no receipt, recurring bill, item share or settlement). This
    /// limits deletion to mistakenly-added members and never orphans history.
    func canDeletePerson(id personId: UUID) -> Bool {
        guard readOnlyReason == nil else { return false }
        guard people.contains(where: { $0.id == personId }) else { return false }
        let isReferenced = receipts.contains { $0.payerPersonId == personId }
            || recurringBills.contains { $0.payerPersonId == personId }
            || itemShares.contains { $0.personId == personId }
            || settlements.contains { $0.fromPersonId == personId || $0.toPersonId == personId }
        return !isReferenced
    }

    @discardableResult
    func deletePerson(id personId: UUID) -> Bool {
        guard readOnlyReason == nil else { return false }
        guard canDeletePerson(id: personId) else { return false }
        people.removeAll { $0.id == personId }
        balanceBasis[personId] = nil
        balances[personId] = nil
        rebuildActivityCache()
        return saveSnapshot()
    }

    @discardableResult
    func recordSettlement(person: Person, currency: Currency, amountMinor: Int, date: Date = .now) -> Settlement? {
        guard readOnlyReason == nil else { return nil }
        let currentBalanceMinor = balances[person.id]?.amount(for: currency) ?? 0
        guard currentBalanceMinor != 0, amountMinor > 0 else { return nil }

        let settlementAmountMinor = min(amountMinor, SettlementViewModel.absoluteMinorUnits(currentBalanceMinor))
        let settlement = Settlement(
            id: UUID(),
            fromPersonId: currentBalanceMinor > 0 ? person.id : selfPerson.id,
            toPersonId: currentBalanceMinor > 0 ? selfPerson.id : person.id,
            currency: currency,
            amountMinor: settlementAmountMinor,
            date: date,
            note: nil,
            createdAt: .now
        )

        settlements.append(settlement)
        recalculateBalances()
        return saveSnapshot() ? settlement : nil
    }

    @discardableResult
    func deleteSettlement(id settlementId: UUID) -> Bool {
        guard readOnlyReason == nil else { return false }
        guard settlements.contains(where: { $0.id == settlementId }) else { return false }
        retireFishIDs([settlementId])
        settlements.removeAll { $0.id == settlementId }
        recalculateBalances()
        return saveSnapshot()
    }

    /// People who still have a nonzero balance in either currency, largest
    /// combined magnitude first — the working set of the settlement overview.
    var outstandingPeople: [Person] {
        people
            .filter { person in
                let totals = balances[person.id] ?? .zero
                return totals.usd != 0 || totals.rmb != 0
            }
            .sorted { lhs, rhs in
                let lhsMagnitude = combinedMagnitude(for: lhs)
                let rhsMagnitude = combinedMagnitude(for: rhs)
                if lhsMagnitude != rhsMagnitude { return lhsMagnitude > rhsMagnitude }
                return lhs.createdAt < rhs.createdAt
            }
    }

    /// Totals across everyone for one currency: how much is owed to me and how
    /// much I owe, for the overview headline.
    func outstandingTotal(for currency: Currency) -> (theyOweMe: Int, iOwe: Int) {
        var theyOweMe = 0
        var iOwe = 0
        for person in people {
            let amount = balances[person.id]?.amount(for: currency) ?? 0
            if amount > 0 {
                theyOweMe += amount
            } else if amount < 0 {
                iOwe += SettlementViewModel.absoluteMinorUnits(amount)
            }
        }
        return (theyOweMe, iOwe)
    }

    /// Records a full settlement for every person/currency with a nonzero
    /// balance in one batch (single recalculation + save), zeroing all balances.
    /// Returns the number of settlements created.
    @discardableResult
    func settleAllBalances() -> Int {
        guard readOnlyReason == nil else { return 0 }
        var created = 0
        for person in people {
            let totals = balances[person.id] ?? .zero
            for currency in Currency.allCases {
                let amount = totals.amount(for: currency)
                guard amount != 0 else { continue }
                settlements.append(
                    Settlement(
                        id: UUID(),
                        fromPersonId: amount > 0 ? person.id : selfPerson.id,
                        toPersonId: amount > 0 ? selfPerson.id : person.id,
                        currency: currency,
                        amountMinor: SettlementViewModel.absoluteMinorUnits(amount),
                        date: .now,
                        note: nil,
                        createdAt: .now
                    )
                )
                created += 1
            }
        }
        guard created > 0 else { return 0 }
        recalculateBalances()
        return saveSnapshot() ? created : 0
    }

    private func combinedMagnitude(for person: Person) -> Int {
        let totals = balances[person.id] ?? .zero
        return SettlementViewModel.absoluteMinorUnits(totals.usd) + SettlementViewModel.absoluteMinorUnits(totals.rmb)
    }

    /// 已入账的分账记录，供分账页"按上次的分法预填"查阅。
    var splitHistory: SplitHistory {
        SplitHistory(receipts: receipts, items: receiptItems, shares: itemShares)
    }

    func hasReceiptMembers(_ receipt: Receipt, shares: [ItemShare]) -> Bool {
        let ids = Set(people.map(\.id)).union([selfPerson.id])
        return ids.contains(receipt.payerPersonId) && shares.allSatisfy { ids.contains($0.personId) }
    }

    func recordReceipt(_ receipt: Receipt, items: [ReceiptItem], shares: [ItemShare], onSaved: () -> Void = {}) {
        guard readOnlyReason == nil else { return }
        guard hasReceiptMembers(receipt, shares: shares) else { return }
        let pendingPhoto = moveHistory?.pending.contains { $0.id == receipt.id } == true
        guard !receipts.contains(where: { $0.id == receipt.id }),
              pendingPhoto || !(retiredFishIDs ?? []).contains(receipt.id) else { return }
        if pendingPhoto { retiredFishIDs?.removeAll { $0 == receipt.id } }
        receipts.append(receipt)
        receiptItems.append(contentsOf: items)
        itemShares.append(contentsOf: shares)
        finishMovePhoto(receipt.id)
        recalculateBalances()
        if saveSnapshot(), storage != nil { onSaved() }
    }

    @discardableResult
    func updateReceipt(_ receipt: Receipt, items: [ReceiptItem], shares: [ItemShare], original: FishGraph? = nil) -> Bool {
        if let original, FishGraph.read(receipt.id, in: currentSnapshot) != original { return false }
        guard readOnlyReason == nil else { return false }
        guard hasReceiptMembers(receipt, shares: shares) else { return false }
        guard let receiptIndex = receipts.firstIndex(where: { $0.id == receipt.id }) else { return false }

        receipts[receiptIndex] = receipt
        replaceReceiptGraph(receiptId: receipt.id, items: items, shares: shares)
        recalculateBalances()
        return saveSnapshot()
    }

    @discardableResult
    func deleteReceipt(id receiptId: UUID, original: FishGraph? = nil) -> Bool {
        if let original, FishGraph.read(receiptId, in: currentSnapshot) != original { return false }
        guard readOnlyReason == nil else { return false }
        guard receipts.contains(where: { $0.id == receiptId }) else { return false }
        retireFishIDs([receiptId])

        receipts.removeAll { $0.id == receiptId }
        replaceReceiptGraph(receiptId: receiptId, items: [], shares: [])
        recalculateBalances()
        return saveSnapshot()
    }

    /// All receipts matching a merchant-name query and an optional currency,
    /// sorted newest first (by receipt date, then insertion). Powers the
    /// searchable "所有账单" list.
    func receipts(matching query: String, currency: Currency?) -> [Receipt] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return receipts
            .filter { currency == nil || $0.currency == currency }
            .filter { trimmed.isEmpty || $0.merchantName.localizedCaseInsensitiveContains(trimmed) }
            .sorted { lhs, rhs in
                if lhs.date != rhs.date { return lhs.date > rhs.date }
                return lhs.createdAt > rhs.createdAt
            }
    }

    // A receipt stores the printed day at UTC midnight. Project only the live
    // clock into those coordinates, leaving stored receipt dates untouched.
    static func receiptClock(_ instant: Date, in zone: TimeZone = .autoupdatingCurrent) -> Date {
        instant.addingTimeInterval(TimeInterval(zone.secondsFromGMT(for: instant)))
    }

    var thisWeekSpend: CurrencyBalanceTotals {
        mySpendTotals(in: Self.naturalWeekInterval(containing: Self.receiptClock(.now)))
    }

    var thisMonthSpend: CurrencyBalanceTotals {
        mySpendTotals(in: Self.naturalMonthInterval(containing: Self.receiptClock(.now)))
    }

    func mySpendMinor(in interval: DateInterval, currency: Currency) -> Int {
        mySpendTotals(in: interval).amount(for: currency)
    }

    /// 区间内"我"参与的账单数和平均每单花费（按币种）。
    func myReceiptStats(in interval: DateInterval, currency: Currency) -> (receiptCount: Int, averageMinor: Int) {
        var count = 0
        var totalMinor = 0
        for receipt in receipts where receipt.currency == currency && Self.interval(interval, contains: receipt.date) {
            let spendMinor = mySpend(for: receipt)
            guard spendMinor > 0 else { continue }
            count += 1
            totalMinor += spendMinor
        }
        return (count, count > 0 ? totalMinor / count : 0)
    }

    func merchantSpends(in interval: DateInterval, currency: Currency, limit: Int = 5) -> [MerchantSpend] {
        var totals: [String: Int] = [:]
        for receipt in receipts where receipt.currency == currency && Self.interval(interval, contains: receipt.date) {
            let spendMinor = mySpend(for: receipt)
            guard spendMinor > 0 else { continue }
            let name = receipt.merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
            totals[name.isEmpty ? "未知商家" : name, default: 0] += spendMinor
        }
        return totals
            .map { MerchantSpend(name: $0.key, amountMinor: $0.value) }
            .sorted { lhs, rhs in
                if lhs.amountMinor != rhs.amountMinor { return lhs.amountMinor > rhs.amountMinor }
                return lhs.name < rhs.name
            }
            .prefix(limit)
            .map { $0 }
    }

    func topItemSpends(in interval: DateInterval, currency: Currency, limit: Int = 5) -> [ItemSpend] {
        let matchingReceiptIds = Set(
            receipts
                .filter { $0.currency == currency && Self.interval(interval, contains: $0.date) }
                .map(\.id)
        )
        let itemsById = Dictionary(uniqueKeysWithValues: receiptItems.map { ($0.id, $0) })

        var counts: [String: Int] = [:]
        var amounts: [String: Int] = [:]
        for share in itemShares where share.personId == selfPerson.id && share.amountMinor > 0 {
            guard let item = itemsById[share.receiptItemId],
                  matchingReceiptIds.contains(item.receiptId) else { continue }
            counts[item.name, default: 0] += 1
            amounts[item.name, default: 0] += share.amountMinor
        }
        return counts
            .map { ItemSpend(name: $0.key, count: $0.value, amountMinor: amounts[$0.key] ?? 0) }
            .sorted { lhs, rhs in
                if lhs.amountMinor != rhs.amountMinor { return lhs.amountMinor > rhs.amountMinor }
                return lhs.name < rhs.name
            }
            .prefix(limit)
            .map { $0 }
    }

    /// My spend grouped by receipt category within an interval/currency, biggest
    /// first. Receipts with no category count as `.other`.
    func categorySpends(in interval: DateInterval, currency: Currency) -> [CategorySpend] {
        var totals: [ReceiptCategory: Int] = [:]
        for receipt in receipts where receipt.currency == currency && Self.interval(interval, contains: receipt.date) {
            let spendMinor = mySpend(for: receipt)
            guard spendMinor > 0 else { continue }
            totals[receipt.category ?? .other, default: 0] += spendMinor
        }
        return totals
            .map { CategorySpend(category: $0.key, amountMinor: $0.value) }
            .sorted { lhs, rhs in
                if lhs.amountMinor != rhs.amountMinor { return lhs.amountMinor > rhs.amountMinor }
                return lhs.category.sortOrder < rhs.category.sortOrder
            }
    }

    static func recentNaturalWeeks(count: Int, containing date: Date = .now) -> [DateInterval] {
        recentIntervals(count: count, containing: date, intervalFor: naturalWeekInterval(containing:))
    }

    static func recentNaturalMonths(count: Int, containing date: Date = .now) -> [DateInterval] {
        recentIntervals(count: count, containing: date, intervalFor: naturalMonthInterval(containing:))
    }

    private static func recentIntervals(
        count: Int,
        containing date: Date,
        intervalFor: (Date) -> DateInterval
    ) -> [DateInterval] {
        var intervals: [DateInterval] = []
        var anchor = date
        for _ in 0..<max(count, 0) {
            let interval = intervalFor(anchor)
            intervals.append(interval)
            anchor = interval.start.addingTimeInterval(-1)
        }
        return intervals.reversed()
    }

    private func mySpend(for receipt: Receipt) -> Int {
        selfSpendByReceiptId[receipt.id] ?? 0
    }

    private static func interval(_ interval: DateInterval, contains date: Date) -> Bool {
        date >= interval.start && date < interval.end
    }

    func mySpendTotals(in interval: DateInterval) -> CurrencyBalanceTotals {
        var usd = 0
        var rmb = 0
        for receipt in receipts where Self.interval(interval, contains: receipt.date) {
            let spend = selfSpendByReceiptId[receipt.id] ?? 0
            guard spend != 0 else { continue }
            switch receipt.currency {
            case .usd:
                usd += spend
            case .rmb:
                rmb += spend
            }
        }
        return CurrencyBalanceTotals(usd: usd, rmb: rmb)
    }

    static func naturalWeekInterval(containing date: Date) -> DateInterval {
        spendCalendar.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: date, duration: 0)
    }

    static func naturalMonthInterval(containing date: Date) -> DateInterval {
        spendCalendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 0)
    }

    // Receipt dates parsed from the YYYY-MM-DD on the receipt are stored as UTC
    // midnight, so week/month boundaries are computed in UTC with Monday-first
    // weeks to keep a receipt inside the natural week of its printed date.
    private static let spendCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        return calendar
    }()

    func activities(for person: Person) -> [LedgerActivity] {
        activitiesByPersonId[person.id] ?? []
    }

    /// Per-item breakdown of one receipt for a person, for expanding an activity
    /// row. Returns `nil` when the receipt no longer exists or the person has no
    /// stake in it. The breakdown reflects whoever owes on this receipt: when I
    /// paid it's the other person's items, when they paid it's mine.
    func receiptBreakdown(receiptId: UUID, person: Person) -> ReceiptBreakdownDisplay? {
        guard let receipt = receipts.first(where: { $0.id == receiptId }),
              let activity = receiptActivity(for: receipt, person: person) else { return nil }

        let netMinor = activity.amountMinor
        let owingPersonId = netMinor > 0 ? person.id : selfPerson.id
        let breakdown = LedgerCalculator.responsibilityBreakdown(
            personId: owingPersonId,
            receipt: receipt,
            receiptItems: receiptItems,
            itemShares: itemShares,
            people: [selfPerson] + people
        )

        return ReceiptBreakdownDisplay(
            owingPersonName: owingPersonId == selfPerson.id ? selfPerson.name : person.name,
            lineItems: breakdown.lineItems,
            adjustmentMinor: breakdown.adjustmentMinor,
            currency: receipt.currency,
            netMinor: netMinor
        )
    }

    /// People to show in the main list: anyone with an open balance, plus anyone
    /// brand new who has no ledger history yet (so a just-added member stays put
    /// instead of hiding in the settled group).
    var activePeople: [Person] {
        people.filter { person in
            let totals = balances[person.id] ?? .zero
            return totals.usd != 0 || totals.rmb != 0 || !hasLedgerHistory(person)
        }
    }

    /// People whose balance has been fully settled to zero but who have a history
    /// of receipts or settlements — collapsed into the "已结清" group.
    var settledPeople: [Person] {
        people.filter { person in
            let totals = balances[person.id] ?? .zero
            return totals.usd == 0 && totals.rmb == 0 && hasLedgerHistory(person)
        }
    }

    private func hasLedgerHistory(_ person: Person) -> Bool {
        !(activitiesByPersonId[person.id]?.isEmpty ?? true)
    }

    private func recalculateBalances() {
        var nextBalances = Dictionary(uniqueKeysWithValues: people.map { person in
            (person.id, CurrencyBalanceTotals.zero)
        })
        var initial = balanceBasis.flatMap { personId, totals in
            [
                PersonCurrencyBalance(personId: personId, currency: .usd, netMinor: totals.usd),
                PersonCurrencyBalance(personId: personId, currency: .rmb, netMinor: totals.rmb)
            ]
        }
        initial.append(
            contentsOf: LedgerCalculator.receiptBalances(
                receipts: receipts,
                receiptItems: receiptItems,
                itemShares: itemShares,
                people: [selfPerson] + people,
                selfPersonId: selfPerson.id
            )
        )
        let appliedBalances = LedgerCalculator.applySettlements(initial: initial, settlements: settlements, selfPersonId: selfPerson.id)
        for balance in appliedBalances {
            var totals = nextBalances[balance.personId] ?? .zero
            switch balance.currency {
            case .usd:
                totals.usd = balance.netMinor
            case .rmb:
                totals.rmb = balance.netMinor
            }
            nextBalances[balance.personId] = totals
        }
        balances = nextBalances
        rebuildActivityCache()
        rebuildStatsCache()
    }

    /// Precomputes my responsibility per receipt once, so spend/stats reads are
    /// cheap dictionary lookups instead of per-receipt responsibility math.
    private func rebuildStatsCache() {
        let allPeople = [selfPerson] + people
        let itemsByReceiptId = Dictionary(grouping: receiptItems, by: \.receiptId)
        let sharesByItemId = Dictionary(grouping: itemShares, by: \.receiptItemId)
        var byReceiptId: [UUID: Int] = [:]
        for receipt in receipts {
            let receiptItemsForReceipt = itemsByReceiptId[receipt.id, default: []]
            let sharesForReceipt = receiptItemsForReceipt.flatMap { sharesByItemId[$0.id, default: []] }
            let selfSpend = LedgerCalculator.responsibilities(
                for: receipt,
                receiptItems: receiptItemsForReceipt,
                itemShares: sharesForReceipt,
                people: allPeople
            )[selfPerson.id] ?? 0
            if selfSpend != 0 {
                byReceiptId[receipt.id] = selfSpend
            }
        }
        selfSpendByReceiptId = byReceiptId
    }

    /// Recomputes every person's sorted activity feed in one pass. Receipt
    /// balances are evaluated once per receipt (not once per person), then fanned
    /// out to each owing person, so cost is O(receipts) instead of
    /// O(people × receipts). Must be called after any change to receipts,
    /// settlements, or people (including name edits, which feed activity subtitles).
    private func rebuildActivityCache() {
        let allPeople = [selfPerson] + people
        let itemsByReceiptId = Dictionary(grouping: receiptItems, by: \.receiptId)
        let sharesByItemId = Dictionary(grouping: itemShares, by: \.receiptItemId)
        let peopleById = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })

        var byPersonId: [UUID: [LedgerActivity]] = Dictionary(
            uniqueKeysWithValues: people.map { ($0.id, [LedgerActivity]()) }
        )

        for receipt in receipts {
            let receiptItemsForReceipt = itemsByReceiptId[receipt.id, default: []]
            let sharesForReceipt = receiptItemsForReceipt.flatMap { sharesByItemId[$0.id, default: []] }
            let receiptBalances = LedgerCalculator.receiptBalances(
                receipts: [receipt],
                receiptItems: receiptItemsForReceipt,
                itemShares: sharesForReceipt,
                people: allPeople,
                selfPersonId: selfPerson.id
            )
            let subtitle = receiptPayerDescription(for: receipt)
            for balance in receiptBalances where balance.personId != selfPerson.id && balance.netMinor != 0 {
                guard byPersonId[balance.personId] != nil else { continue }
                byPersonId[balance.personId]?.append(
                    LedgerActivity(
                        id: receipt.id,
                        kind: .receipt,
                        title: receipt.merchantName.shopTitle,
                        subtitle: subtitle,
                        currency: receipt.currency,
                        amountMinor: balance.netMinor,
                        date: receipt.date
                    )
                )
            }
        }

        for settlement in settlements {
            let otherPersonId = settlement.fromPersonId == selfPerson.id ? settlement.toPersonId : settlement.fromPersonId
            guard let person = peopleById[otherPersonId],
                  let activity = settlementActivity(for: settlement, person: person) else { continue }
            byPersonId[person.id]?.append(activity)
        }

        for personId in byPersonId.keys {
            byPersonId[personId]?.sort { lhs, rhs in
                if lhs.date != rhs.date {
                    return lhs.date > rhs.date
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }

        activitiesByPersonId = byPersonId
    }

    private func replaceReceiptGraph(receiptId: UUID, items: [ReceiptItem], shares: [ItemShare]) {
        let existingItemIds = Set(receiptItems.filter { $0.receiptId == receiptId }.map(\.id))
        receiptItems.removeAll { $0.receiptId == receiptId }
        itemShares.removeAll { existingItemIds.contains($0.receiptItemId) }

        let replacementItemIds = Set(items.map(\.id))
        receiptItems.append(contentsOf: items)
        itemShares.append(contentsOf: shares.filter { replacementItemIds.contains($0.receiptItemId) })
    }

    private func receiptActivity(for receipt: Receipt, person: Person) -> LedgerActivity? {
        let receiptItemsForReceipt = receiptItems.filter { $0.receiptId == receipt.id }
        let itemIds = Set(receiptItemsForReceipt.map(\.id))
        let sharesForReceipt = itemShares.filter { itemIds.contains($0.receiptItemId) }
        let amountMinor = LedgerCalculator.receiptBalances(
            receipts: [receipt],
            receiptItems: receiptItemsForReceipt,
            itemShares: sharesForReceipt,
            people: [selfPerson] + people,
            selfPersonId: selfPerson.id
        )
        .first { $0.personId == person.id }?
        .netMinor ?? 0

        guard amountMinor != 0 else { return nil }

        return LedgerActivity(
            id: receipt.id,
            kind: .receipt,
            title: receipt.merchantName.shopTitle,
            subtitle: receiptPayerDescription(for: receipt),
            currency: receipt.currency,
            amountMinor: amountMinor,
            date: receipt.date
        )
    }

    private func settlementActivity(for settlement: Settlement, person: Person) -> LedgerActivity? {
        let amountMinor: Int
        let subtitle: String
        if settlement.fromPersonId == person.id && settlement.toPersonId == selfPerson.id {
            amountMinor = -settlement.amountMinor
            subtitle = "\(person.name) 支付"
        } else if settlement.fromPersonId == selfPerson.id && settlement.toPersonId == person.id {
            amountMinor = settlement.amountMinor
            subtitle = "我支付"
        } else {
            return nil
        }

        return LedgerActivity(
            id: settlement.id,
            kind: .settlement,
            title: "结清",
            subtitle: subtitle,
            currency: settlement.currency,
            amountMinor: amountMinor,
            date: settlement.date
        )
    }

    private func receiptPayerDescription(for receipt: Receipt) -> String {
        if receipt.payerPersonId == selfPerson.id {
            return "我付款"
        }
        if let payer = people.first(where: { $0.id == receipt.payerPersonId }) {
            return "\(payer.name) 付款"
        }
        return "其他人付款"
    }

    private static func migratedBalanceBasis(from snapshot: LedgerSnapshot) -> [UUID: CurrencyBalanceTotals] {
        guard snapshot.retiredFishIDs == nil, !snapshot.receipts.isEmpty else { return snapshot.balanceBasis }

        let receiptBalanceBasis = CurrencyBalanceTotals.from(
            balances: LedgerCalculator.receiptBalances(
                receipts: snapshot.receipts,
                receiptItems: snapshot.receiptItems,
                itemShares: snapshot.itemShares,
                people: [snapshot.selfPerson] + snapshot.people,
                selfPersonId: snapshot.selfPerson.id
            )
        )

        var migratedBalanceBasis = snapshot.balanceBasis
        for (personId, receiptTotals) in receiptBalanceBasis {
            guard var totals = migratedBalanceBasis[personId] else { continue }
            totals.usd = Self.removingLegacyReceiptTotalIfPresent(from: totals.usd, receiptTotal: receiptTotals.usd)
            totals.rmb = Self.removingLegacyReceiptTotalIfPresent(from: totals.rmb, receiptTotal: receiptTotals.rmb)
            migratedBalanceBasis[personId] = totals
        }
        return migratedBalanceBasis
    }

    private static func removingLegacyReceiptTotalIfPresent(from storedTotal: Int, receiptTotal: Int) -> Int {
        guard receiptTotal != 0, storedTotal != 0 else { return storedTotal }
        guard (storedTotal > 0) == (receiptTotal > 0) else { return storedTotal }
        guard SettlementViewModel.absoluteMinorUnits(storedTotal) >= SettlementViewModel.absoluteMinorUnits(receiptTotal) else {
            return storedTotal
        }
        return storedTotal - receiptTotal
    }

    private func nextThemeColorHex() -> String {
        Self.themeColorPalette[people.count % Self.themeColorPalette.count]
    }

    /// Forces any debounced snapshot write to complete now. Call when the app is
    /// about to be backgrounded so a pending change is never lost.
    func flushPendingSave() {
        guard readOnlyReason == nil else { return }
        storage?.flush()
    }

    /// No upload or ACK from an unpersisted, partially read or still changing ledger.
    @MainActor
    func durableFishSnapshot() throws -> LedgerSnapshot {
        // A failed write can be retried only if the primary still proves our old book.
        // A different book needs a fresh model before recovering the pending intent.
        guard !recoveringFish, readOnlyReason == nil || readOnlyReason == .unverifiedWrite,
              let storage else { throw FishDraftIssue.notPersisted }
        storage.flush()
        let current = currentSnapshot
        guard var saved = storage.persistedFishSnapshot() else {
            let empty = LedgerSnapshot(selfPerson: current.selfPerson, people: [], balanceBasis: [:],
                                       settlements: [], receipts: [], receiptItems: [], itemShares: [])
            guard verifiedPrimary == nil, current == empty, storage.fishCanStartEmpty() else {
                throw FishDraftIssue.notPersisted
            }
            readOnlyReason = nil
            return empty
        }
        guard saved == verifiedPrimary else { throw FishDraftIssue.notPersisted }
        // Compare in the same representation used by init. No migration write on sync.
        if saved != current { saved.balanceBasis = Self.migratedBalanceBasis(from: saved) }
        guard saved == current else { throw FishDraftIssue.notPersisted }
        _ = try LedgerBackup.fishSnapshot(saved)
        if readOnlyReason == .unverifiedWrite { readOnlyReason = nil }
        return saved
    }

    /// Stage a complete candidate without changing the observed ledger. The
    /// caller already wrote the intent and will recover it after this returns.
    @MainActor
    func commitFish(receipt: Receipt, items: [ReceiptItem], shares: [ItemShare]) throws -> LedgerSnapshot {
        guard storage != nil else { throw FishDraftIssue.notPersisted }
        var candidate = try durableFishSnapshot()
        guard !candidate.receipts.contains(where: { $0.id == receipt.id }),
              !(candidate.retiredFishIDs ?? []).contains(receipt.id) else { throw FishDraftIssue.alreadyRecorded }
        guard let revision = receipt.desktopRevision, (1...LedgerBackup.maxFishInteger).contains(revision) else {
            throw FishDraftIssue.invalid
        }
        try LedgerBackup.checkFishReceipt(receipt, items: items, shares: shares)
        candidate.retiredFishIDs = candidate.retiredFishIDs ?? []
        candidate.receipts.append(receipt)
        candidate.receiptItems.append(contentsOf: items)
        candidate.itemShares.append(contentsOf: shares)
        return try commitFish(candidate)
    }

    func freezeFish() {
        if readOnlyReason == nil || readOnlyReason == .unverifiedWrite { recoveringFish = true }
    }

    @MainActor
    func reloadFishWrite() throws {
        recoveringFish = false
        guard readOnlyReason == .unverifiedWrite, let storage else { return }
        storage.flush()
        if let attemptedFishWrite, storage.persistedFishSnapshot() == attemptedFishWrite {
            verifiedPrimary = attemptedFishWrite
            lastVerifiedSnapshot = attemptedFishWrite
            retiredFishIDs = attemptedFishWrite.retiredFishIDs
            applySnapshot(attemptedFishWrite)
            history.open(attemptedFishWrite)
        }
        _ = try durableFishSnapshot()
        attemptedFishWrite = nil
    }

    @MainActor
    func commitFish(_ candidate: LedgerSnapshot) throws -> LedgerSnapshot {
        guard let storage else { throw FishDraftIssue.notPersisted }
        _ = try LedgerBackup.fishSnapshot(candidate)
        attemptedFishWrite = candidate
        guard persist(candidate, to: storage, origin: .fish) else { throw FishDraftIssue.notPersisted }
        attemptedFishWrite = nil
        retiredFishIDs = candidate.retiredFishIDs
        applySnapshot(candidate)
        return candidate
    }

    /// Only acknowledge a remote ticket after the debounced ledger write can be read back.
    func persistedDesktopRevisions() -> [UUID: Int] {
        guard readOnlyReason == nil else { return [:] }
        storage?.flush()
        var revisions: [UUID: Int] = [:]
        for receipt in storage?.persistedFishSnapshot()?.receipts ?? [] {
            revisions[receipt.id] = receipt.desktopRevision
        }
        return revisions
    }

    /// The full ledger as a serializable snapshot — used both for persistence and
    /// for the manual export/import backup.
    var currentSnapshot: LedgerSnapshot {
        var snapshot = LedgerSnapshot(
            selfPerson: selfPerson,
            people: people,
            balanceBasis: balanceBasis,
            settlements: settlements,
            receipts: receipts,
            receiptItems: receiptItems,
            itemShares: itemShares,
            pantryProfiles: pantryProfiles,
            pantryStockRecords: pantryStockRecords,
            recurringBills: recurringBills,
            pendingRecurringAmountEntries: pendingRecurringAmountEntries
        )
        snapshot.retiredFishIDs = retiredFishIDs
        snapshot.excludedPantryReceiptItemIDs = excludedPantryReceiptItemIDs
        snapshot.moveHistory = moveHistory
        return snapshot
    }

    // MARK: - 商品档案

    /// 新增或更新一条档案。按**严格键**认人：单位重量是 SKU 特有的，
    /// 不能拿同类食物的来顶（营养的继承在 `PantryProfileResolver` 里做）。
    func upsertPantryProfile(_ profile: PantryProfile) {
        guard readOnlyReason == nil else { return }
        var updated = profile
        updated.updatedAt = Date()
        if let index = pantryProfiles.firstIndex(where: { $0.strictKey == updated.strictKey }) {
            pantryProfiles[index] = updated
        } else {
            pantryProfiles.append(updated)
        }
        saveSnapshot()
    }

    func deletePantryProfile(strictKey: String) {
        guard readOnlyReason == nil else { return }
        guard pantryProfiles.contains(where: { $0.strictKey == strictKey }) else { return }
        pantryProfiles.removeAll { $0.strictKey == strictKey }
        saveSnapshot()
    }

    /// 还填不全的商品，按累计花费从高到低——先填花钱多的那几个。
    var pantryProfileGaps: [PantryProfileGap] {
        PantryProfileResolver.gaps(receipts: receipts, items: pantryItems, profiles: pantryProfiles)
    }

    /// 模型估出来的档案批量写入。
    ///
    /// **绝不覆盖用户手填的**：估算再准也只是常识推断，用户照着包装抄的才是实测值。
    /// 返回真正写进去的条数，好让界面说清楚「认出来几个」。
    @discardableResult
    func applyEstimatedProfiles(_ estimated: [PantryProfile]) -> Int {
        guard readOnlyReason == nil else { return 0 }
        var applied = 0
        for profile in estimated {
            if let existing = pantryProfiles.first(where: { $0.strictKey == profile.strictKey }),
               existing.source == .manual {
                continue
            }
            var updated = profile
            updated.updatedAt = Date()
            if let index = pantryProfiles.firstIndex(where: { $0.strictKey == updated.strictKey }) {
                pantryProfiles[index] = updated
            } else {
                pantryProfiles.append(updated)
            }
            applied += 1
        }
        if applied > 0 && !saveSnapshot() { return 0 }
        return applied
    }

    // MARK: - 冰箱库存

    /// 冰箱里有什么（按采购时间倒序）。生鲜之外的默认不列，见 `PantryPerishability`。
    func pantryStockBatches(includeNonPerishable: Bool = false, asOf: Date = .now) -> [PantryStockBatch] {
        PantryStockCalculator.batches(
            receipts: receipts, items: pantryItems, records: pantryStockRecords,
            profiles: pantryProfiles, asOf: asOf, includeNonPerishable: includeNonPerishable
        )
    }

    /// 记下某一批货的结局。同一批重复确认就更新。
    func upsertPantryStockRecord(_ record: PantryStockRecord) {
        guard readOnlyReason == nil else { return }
        var updated = record
        updated.updatedAt = Date()
        if let index = pantryStockRecords.firstIndex(where: { $0.receiptItemId == updated.receiptItemId }) {
            pantryStockRecords[index] = updated
        } else {
            pantryStockRecords.append(updated)
        }
        saveSnapshot()
    }

    /// 撤销确认，退回按复购周期推断。
    func clearPantryStockRecord(receiptItemId: UUID) {
        guard readOnlyReason == nil else { return }
        guard pantryStockRecords.contains(where: { $0.receiptItemId == receiptItemId }) else { return }
        pantryStockRecords.removeAll { $0.receiptItemId == receiptItemId }
        saveSnapshot()
    }

    /// 左滑「吃完了」：当场记一条零浪费的确认，不开浮层。
    func markPantryBatchFinished(_ batch: PantryStockBatch, at date: Date = Date()) {
        guard readOnlyReason == nil else { return }
        upsertPantryStockRecord(
            PantryStockRecord(
                id: batch.record?.id ?? UUID(),
                receiptItemId: batch.id,
                finishedAt: date,
                wastedFraction: 0
            )
        )
    }

    /// 长按改「会不会坏」。按宽松键记，同一种东西下次自动对。
    func setPerishabilityOverride(looseKey: String, displayName: String, isPerishable: Bool) {
        guard readOnlyReason == nil else { return }
        let matches = pantryProfiles.indices.filter { pantryProfiles[$0].looseKey == looseKey }
        if matches.isEmpty {
            upsertPantryProfile(PantryProfile(
                strictKey: looseKey,
                looseKey: looseKey,
                displayName: displayName,
                source: .manual,
                isPerishableOverride: isPerishable
            ))
            return
        }
        for index in matches {
            pantryProfiles[index].isPerishableOverride = isPerishable
            pantryProfiles[index].updatedAt = Date()
        }
        saveSnapshot()
    }

    /// 按推算早该吃完、但还没确认过的批次。
    var pantryPresumedFinished: [PantryStockBatch] {
        pantryStockBatches().filter { $0.state == .presumedFinished }
    }

    /// 一次confirm掉所有「推算早该吃完」的批次，日期就用推算的那天。
    ///
    /// 确认一批货原来要点三下（选中 → 打开面板 → 保存），而绝大多数批次的答案
    /// 就是「吃完了」。一条条点是**纯粹的体力活**，也违背了当初定的原则：
    /// 正常路径应该零输入，只有异常（扔了、日期不对）才动手。
    ///
    /// 不做成自动确认——那是替用户编数据。问一次、一次答完 N 条，是这中间的平衡。
    @discardableResult
    func confirmAllPresumedFinished() -> Int {
        guard readOnlyReason == nil else { return 0 }
        let pending = pantryPresumedFinished
        guard !pending.isEmpty else { return 0 }
        for batch in pending {
            guard let finishedAt = batch.projectedFinishAt else { continue }
            pantryStockRecords.append(
                PantryStockRecord(receiptItemId: batch.id, finishedAt: finishedAt, wastedFraction: 0)
            )
        }
        return saveSnapshot() ? pending.count : 0
    }

    /// 个人浪费率——攒够样本才给，见 `PantryStockCalculator.wasteRate`。
    func pantryWasteRate(asOf: Date = .now) -> Double? {
        PantryStockCalculator.wasteRate(batches: pantryStockBatches(includeNonPerishable: true, asOf: asOf))
    }

    // MARK: - 定期账单

    func hasRecurringPayer(_ personId: UUID) -> Bool {
        personId == selfPerson.id || people.contains { $0.id == personId }
    }

    // Check only after attempting catch-up. A failed write can also restore the same bill.
    func isUnchangedRecurringBill(_ bill: RecurringBill) -> Bool {
        readOnlyReason == nil && hasPersistentStore && hasRecurringPayer(bill.payerPersonId)
            && recurringBills.contains(bill) && currentSnapshot == lastVerifiedSnapshot
    }

    @discardableResult
    func upsertRecurringBill(_ bill: RecurringBill, generatingThrough now: Date? = nil, calendar: Calendar = .current) -> Bool {
        guard readOnlyReason == nil, hasRecurringPayer(bill.payerPersonId) else { return false }
        if let index = recurringBills.firstIndex(where: { $0.id == bill.id }) {
            recurringBills[index] = bill
        } else {
            recurringBills.append(bill)
        }
        // The editor confirms the rule and its due entries in a single verified write.
        if let now {
            _ = stageDueRecurringBills(now: now, calendar: calendar)
        }
        return saveSnapshot(origin: .recurring)
    }

    @discardableResult
    func deleteRecurringBill(id billId: UUID) -> Bool {
        guard readOnlyReason == nil else { return false }
        guard recurringBills.contains(where: { $0.id == billId }) else { return false }
        recurringBills.removeAll { $0.id == billId }
        pendingRecurringAmountEntries.removeAll { $0.billId == billId }
        return saveSnapshot(origin: .recurring)
    }

    /// 把到期的定期账单补进账本。固定金额直接入账；浮动金额只生成待填条目，
    /// 绝不拿上一期的数填。新增的 Receipt / 待填条目和推进后的水位线同一次保存。
    @discardableResult
    func generateDueRecurringBills(now: Date = .now, calendar: Calendar = .current) -> Int {
        guard readOnlyReason == nil else { return 0 }
        let created = stageDueRecurringBills(now: now, calendar: calendar)
        guard created > 0 else { return 0 }
        return saveSnapshot(origin: .recurring) ? created : 0
    }

    private func stageDueRecurringBills(now: Date, calendar: Calendar) -> Int {
        var created = 0
        var newReceipts: [Receipt] = []
        var newItems: [ReceiptItem] = []
        var newShares: [ItemShare] = []
        var newPending: [PendingRecurringAmountEntry] = []

        for index in recurringBills.indices {
            var bill = recurringBills[index]
            guard hasRecurringPayer(bill.payerPersonId) else { continue }
            let occurrences = RecurringBillScheduler.occurrences(of: bill, upTo: now, calendar: calendar)
            guard !occurrences.isEmpty else { continue }

            var lastConsumed: Date?
            for occurrence in occurrences {
                if bill.needsAmountInput {
                    let alreadyQueued = pendingRecurringAmountEntries.contains {
                        $0.billId == bill.id && calendar.isDate($0.occurrence, inSameDayAs: occurrence)
                    } || newPending.contains {
                        $0.billId == bill.id && calendar.isDate($0.occurrence, inSameDayAs: occurrence)
                    }
                    if !alreadyQueued {
                        newPending.append(
                            PendingRecurringAmountEntry(id: UUID(), billId: bill.id, occurrence: occurrence)
                        )
                        created += 1
                    }
                    lastConsumed = occurrence
                } else if let amountMinor = bill.amountMinor, amountMinor > 0 {
                    let materialized = RecurringBillMaterializer.materialize(
                        bill: bill,
                        occurrence: occurrence,
                        amountMinor: amountMinor,
                        selfPerson: selfPerson,
                        people: people,
                        calendar: calendar
                    )
                    newReceipts.append(materialized.receipt)
                    newItems.append(contentsOf: materialized.items)
                    newShares.append(contentsOf: materialized.shares)
                    created += 1
                    lastConsumed = occurrence
                }
            }

            if let lastConsumed {
                bill.lastGeneratedOccurrence = lastConsumed
                recurringBills[index] = bill
            }
        }

        guard created > 0 else { return 0 }
        receipts.append(contentsOf: newReceipts)
        receiptItems.append(contentsOf: newItems)
        itemShares.append(contentsOf: newShares)
        pendingRecurringAmountEntries.append(contentsOf: newPending)
        recalculateBalances()
        return created
    }

    @discardableResult
    func fillPendingRecurringAmount(entryId: UUID, amountMinor: Int) -> Bool {
        guard readOnlyReason == nil else { return false }
        guard amountMinor > 0,
              let entryIndex = pendingRecurringAmountEntries.firstIndex(where: { $0.id == entryId })
        else { return false }

        let entry = pendingRecurringAmountEntries[entryIndex]
        guard let bill = recurringBills.first(where: { $0.id == entry.billId }),
              hasRecurringPayer(bill.payerPersonId) else { return false }

        let materialized = RecurringBillMaterializer.materialize(
            bill: bill,
            occurrence: entry.occurrence,
            amountMinor: amountMinor,
            selfPerson: selfPerson,
            people: people
        )
        receipts.append(materialized.receipt)
        receiptItems.append(contentsOf: materialized.items)
        itemShares.append(contentsOf: materialized.shares)
        pendingRecurringAmountEntries.remove(at: entryIndex)
        recalculateBalances()
        return saveSnapshot(origin: .recurring)
    }

    /// Replaces the ledger with a portable v1 backup. Preserve this device's
    /// deletion history and the opening balances supplied by the backup.
    /// Callers must confirm before this wholesale overwrite.
    func replaceLedger(with snapshot: LedgerSnapshot, onSaved: () -> Void = {}) {
        guard readOnlyReason == nil else { return }
        // Portable backups omit the local tombstones that applySnapshot preserves.
        var incomingBook = snapshot
        incomingBook.retiredFishIDs = retiredFishIDs
        guard incomingBook != currentSnapshot else { return }
        if let beforeFishImport = beforeBackupImport ?? beforeFishImport {
            guard Thread.isMainThread, MainActor.assumeIsolated({ beforeFishImport() }) else { return }
        }
        let incoming = Set(snapshot.receipts.map(\.id) + snapshot.settlements.map(\.id))
        retireFishIDs((receipts.map(\.id) + settlements.map(\.id)).filter { !incoming.contains($0) })
        applySnapshot(snapshot)
        if saveSnapshot(origin: .migration, title: "导入了一份备份（\(snapshot.receipts.count) 笔）"), storage != nil { onSaved() }
    }

    @MainActor
    func historyPlan(_ step: HistoryStep, wholeBook: Bool) throws -> HistoryPlan {
        guard readOnlyReason == nil, storage != nil else { throw HistoryProblem.locked }
        return try history.plan(step, wholeBook: wholeBook, current: currentSnapshot)
    }

    @MainActor
    func restoreHistory(_ plan: HistoryPlan) throws {
        guard readOnlyReason == nil, let storage else { throw HistoryProblem.locked }
        guard currentSnapshot == plan.changes.before, currentSnapshot == lastVerifiedSnapshot else {
            throw HistoryProblem.stale
        }
        guard beforeFishImport?() ?? true else { throw HistoryProblem.busy }
        let book = plan.changes.after
        guard persist(book, to: storage, origin: .rollback, title: plan.title) else { throw HistoryProblem.save }
        retiredFishIDs = book.retiredFishIDs
        applySnapshot(book)
        onFishChange?()
    }

    private func finishMovePhoto(_ id: UUID) {
        guard moveHistory?.pending.contains(where: { $0.id == id }) == true else { return }
        moveHistory?.pending.removeAll { $0.id == id }
        moveHistory?.handled.append(id)
    }

    func dismissMovePhoto(_ id: UUID) {
        guard readOnlyReason == nil, let photo = moveHistory?.pending.first(where: { $0.id == id }) else { return }
        finishMovePhoto(id)
        saveSnapshot(origin: .migration, title: "不记这张旧小票：\(photo.merchantName.shopTitle)")
    }

    @discardableResult
    @MainActor func commitMove(_ plan: MovePlan, defaults: UserDefaults = .standard) throws -> HistoryStep? {
        guard let storage, readOnlyReason == nil, currentSnapshot == plan.base else {
            throw MoveProblem("账本变了，请重新打开文件核对。")
        }
        let next = plan.result
        guard next != plan.base else { return nil }
        guard beforeFishImport?() ?? true else { throw HistoryProblem.busy }
        try history.moveImages.prepare(plan.images)
        let prior = history.steps.last?.id
        guard persist(next, to: storage, origin: .migration, title: plan.title) else {
            throw MoveProblem("没有确认保存成功，请重新打开小鱼核对账本。")
        }
        let step = history.steps.last
        retiredFishIDs = next.retiredFishIDs
        applySnapshot(next)
        next.moveHistory?.project(to: defaults)
        onFishChange?()
        return step?.id != prior && step?.origin == .migration ? step : nil
    }

    private func applySnapshot(_ snapshot: LedgerSnapshot) {
        excludedPantryReceiptItemIDs = snapshot.excludedPantryReceiptItemIDs
        moveHistory = snapshot.moveHistory
        selfPerson = snapshot.selfPerson
        members = snapshot.people
        // File backups carry opening balances, not pre-migration cached totals.
        balanceBasis = snapshot.balanceBasis
        settlements = snapshot.settlements
        receipts = snapshot.receipts
        receiptItems = snapshot.receiptItems
        itemShares = snapshot.itemShares
        pantryProfiles = snapshot.pantryProfiles
        pantryStockRecords = snapshot.pantryStockRecords
        recurringBills = snapshot.recurringBills
        pendingRecurringAmountEntries = snapshot.pendingRecurringAmountEntries
        recalculateBalances()
    }

    private func retireFishIDs(_ ids: [UUID]) {
        guard storage != nil, !ids.isEmpty else { return }
        retiredFishIDs = Array(Set(retiredFishIDs ?? []).union(ids)).sorted { $0.uuidString < $1.uuidString }
    }

    private func verifyWriteBase(in storage: LedgerStateStoring) -> Bool {
        let disk = storage.persistedFishSnapshot()
        guard disk == verifiedPrimary, disk != nil || storage.fishCanStartEmpty() else {
            readOnlyReason = .unverifiedWrite
            return false
        }
        return true
    }

    private func persist(_ snapshot: LedgerSnapshot, to storage: LedgerStateStoring,
                         origin: HistoryOrigin = .phone, title: String? = nil) -> Bool {
        // Serialize all model instances on the main thread, including the store's
        // synchronous drain. Never yield between comparing the base and reading back.
        func compareAndWrite() -> Bool {
            guard readOnlyReason == nil, verifyWriteBase(in: storage) else { return false }
            storage.saveSnapshot(snapshot)
            storage.flush()
            guard storage.persistedFishSnapshot() == snapshot else {
                readOnlyReason = .unverifiedWrite
                return false
            }
            if let prior = lastVerifiedSnapshot {
                history.record(from: prior, to: snapshot, origin: origin, title: title)
            }
            verifiedPrimary = snapshot
            lastVerifiedSnapshot = snapshot
            return true
        }
        return Thread.isMainThread ? compareAndWrite() : DispatchQueue.main.sync(execute: compareAndWrite)
    }

    @discardableResult
    private func saveSnapshot(origin: HistoryOrigin = .phone, title: String? = nil) -> Bool {
        guard readOnlyReason == nil else { return false }
        guard let storage else { return true }
        // Compare before upgrading legacy metadata. Reimporting the same book is not a save.
        guard currentSnapshot != lastVerifiedSnapshot else { return false }
        if retiredFishIDs == nil { retiredFishIDs = [] }
        let snapshot = currentSnapshot
        guard persist(snapshot, to: storage, origin: origin, title: title) else {
            // Restore only the UI. Disk may already contain the attempted change.
            if let previous = lastVerifiedSnapshot {
                retiredFishIDs = previous.retiredFishIDs
                applySnapshot(previous)
            }
            return false
        }
        guard let callback = onFishChange else { return true }
        if Thread.isMainThread {
            MainActor.assumeIsolated { callback() }
        } else {
            Task { @MainActor in callback() }
        }
        return true
    }
}

extension ReceiptCategory {
    var displayName: String {
        switch self {
        case .dining: "餐饮"
        case .groceries: "生鲜日用"
        case .transport: "交通"
        case .entertainment: "娱乐"
        case .home: "居家"
        case .health: "医疗"
        case .other: "其他"
        }
    }

    /// SF Symbol for the category — a crisp, themeable vector glyph instead of an
    /// emoji, adapting to tint, dark mode and Dynamic Type for free.
    var symbolName: String {
        switch self {
        case .dining: "fork.knife"
        case .groceries: "cart.fill"
        case .transport: "car.fill"
        case .entertainment: "film.fill"
        case .home: "house.fill"
        case .health: "cross.case.fill"
        case .other: "tag.fill"
        }
    }

    /// Stable display order (matches declaration order), used to break ties.
    var sortOrder: Int {
        Self.allCases.firstIndex(of: self) ?? Self.allCases.count
    }
}

extension String {
    /// What a purchase is called on screen: the old app could save one without a shop name.
    var shopTitle: String { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名商家" : self }
}
