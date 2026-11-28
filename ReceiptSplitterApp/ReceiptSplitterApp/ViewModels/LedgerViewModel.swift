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

@Observable
final class LedgerViewModel {
    private static let themeColorPalette = AppTheme.personColorPalette

    private(set) var selfPerson: Person
    var people: [Person]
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
    private let storage: LedgerStateStoring?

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
        storage: LedgerStateStoring? = nil
    ) {
        self.storage = storage
        if people == nil,
           initialBalances == nil,
           settlements.isEmpty,
           receipts.isEmpty,
           receiptItems.isEmpty,
           itemShares.isEmpty,
           let snapshot = storage?.loadSnapshot() {
            let migratedBalanceBasis = Self.migratedBalanceBasis(from: snapshot)
            self.selfPerson = snapshot.selfPerson
            self.people = snapshot.people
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
            recalculateBalances()
            return
        }

        let seededPeople = people ?? (storage == nil ? [
            Person(id: UUID(), name: "Alice", themeColorHex: AppTheme.alexHex, isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
            Person(id: UUID(), name: "Bob", themeColorHex: AppTheme.miaHex, isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        ] : [])

        self.selfPerson = selfPerson
        self.people = seededPeople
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
    }

    @discardableResult
    func addPerson(name: String, themeColorHex: String? = nil, createdAt: Date = .now) -> Person? {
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
        saveSnapshot()
        return person
    }

    @discardableResult
    func updatePerson(id personId: UUID, name: String, themeColorHex: String) -> Bool {
        guard let index = people.firstIndex(where: { $0.id == personId }) else { return false }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return false }

        people[index].name = trimmedName
        people[index].themeColorHex = themeColorHex
        rebuildActivityCache()
        saveSnapshot()
        return true
    }

    /// Whether a member can be safely removed: only when nothing in the ledger
    /// references them (no receipt they paid, no item share, no settlement). This
    /// limits deletion to mistakenly-added members and never orphans history.
    func canDeletePerson(id personId: UUID) -> Bool {
        guard people.contains(where: { $0.id == personId }) else { return false }
        let isReferenced = receipts.contains { $0.payerPersonId == personId }
            || itemShares.contains { $0.personId == personId }
            || settlements.contains { $0.fromPersonId == personId || $0.toPersonId == personId }
        return !isReferenced
    }

    @discardableResult
    func deletePerson(id personId: UUID) -> Bool {
        guard canDeletePerson(id: personId) else { return false }
        people.removeAll { $0.id == personId }
        balanceBasis[personId] = nil
        balances[personId] = nil
        rebuildActivityCache()
        saveSnapshot()
        return true
    }

    @discardableResult
    func recordSettlement(person: Person, currency: Currency, amountMinor: Int, date: Date = .now) -> Settlement? {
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
        saveSnapshot()
        return settlement
    }

    @discardableResult
    func deleteSettlement(id settlementId: UUID) -> Bool {
        guard settlements.contains(where: { $0.id == settlementId }) else { return false }
        settlements.removeAll { $0.id == settlementId }
        recalculateBalances()
        saveSnapshot()
        return true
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
        saveSnapshot()
        return created
    }

    private func combinedMagnitude(for person: Person) -> Int {
        let totals = balances[person.id] ?? .zero
        return SettlementViewModel.absoluteMinorUnits(totals.usd) + SettlementViewModel.absoluteMinorUnits(totals.rmb)
    }

    /// 已入账的分账记录，供分账页"按上次的分法预填"查阅。
    var splitHistory: SplitHistory {
        SplitHistory(receipts: receipts, items: receiptItems, shares: itemShares)
    }

    func recordReceipt(_ receipt: Receipt, items: [ReceiptItem], shares: [ItemShare]) {
        guard !receipts.contains(where: { $0.id == receipt.id }) else { return }
        receipts.append(receipt)
        receiptItems.append(contentsOf: items)
        itemShares.append(contentsOf: shares)

        recalculateBalances()
        saveSnapshot()
    }

    @discardableResult
    func updateReceipt(_ receipt: Receipt, items: [ReceiptItem], shares: [ItemShare]) -> Bool {
        guard let receiptIndex = receipts.firstIndex(where: { $0.id == receipt.id }) else { return false }

        receipts[receiptIndex] = receipt
        replaceReceiptGraph(receiptId: receipt.id, items: items, shares: shares)
        recalculateBalances()
        saveSnapshot()
        return true
    }

    @discardableResult
    func deleteReceipt(id receiptId: UUID) -> Bool {
        guard receipts.contains(where: { $0.id == receiptId }) else { return false }

        receipts.removeAll { $0.id == receiptId }
        replaceReceiptGraph(receiptId: receiptId, items: [], shares: [])
        recalculateBalances()
        saveSnapshot()
        return true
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

    var thisWeekSpend: CurrencyBalanceTotals {
        mySpendTotals(in: Self.naturalWeekInterval(containing: .now))
    }

    var thisMonthSpend: CurrencyBalanceTotals {
        mySpendTotals(in: Self.naturalMonthInterval(containing: .now))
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
        var byReceiptId: [UUID: Int] = [:]
        for receipt in receipts {
            let receiptItemsForReceipt = itemsByReceiptId[receipt.id, default: []]
            let itemIds = Set(receiptItemsForReceipt.map(\.id))
            let sharesForReceipt = itemShares.filter { itemIds.contains($0.receiptItemId) }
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
        let peopleById = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })

        var byPersonId: [UUID: [LedgerActivity]] = Dictionary(
            uniqueKeysWithValues: people.map { ($0.id, [LedgerActivity]()) }
        )

        for receipt in receipts {
            let receiptItemsForReceipt = itemsByReceiptId[receipt.id, default: []]
            let itemIds = Set(receiptItemsForReceipt.map(\.id))
            let sharesForReceipt = itemShares.filter { itemIds.contains($0.receiptItemId) }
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
                        title: receipt.merchantName,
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
            title: receipt.merchantName,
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
        guard !snapshot.receipts.isEmpty else { return snapshot.balanceBasis }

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
        storage?.flush()
    }

    /// Only acknowledge a remote ticket after the debounced ledger write can be read back.
    func persistedDesktopRevisions() -> [UUID: Int] {
        storage?.flush()
        var revisions: [UUID: Int] = [:]
        for receipt in storage?.loadSnapshot()?.receipts ?? [] {
            revisions[receipt.id] = receipt.desktopRevision
        }
        return revisions
    }

    /// The full ledger as a serializable snapshot — used both for persistence and
    /// for the manual export/import backup.
    var currentSnapshot: LedgerSnapshot {
        LedgerSnapshot(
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
    }

    // MARK: - 商品档案

    /// 新增或更新一条档案。按**严格键**认人：单位重量是 SKU 特有的，
    /// 不能拿同类食物的来顶（营养的继承在 `PantryProfileResolver` 里做）。
    func upsertPantryProfile(_ profile: PantryProfile) {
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
        guard pantryProfiles.contains(where: { $0.strictKey == strictKey }) else { return }
        pantryProfiles.removeAll { $0.strictKey == strictKey }
        saveSnapshot()
    }

    /// 还填不全的商品，按累计花费从高到低——先填花钱多的那几个。
    var pantryProfileGaps: [PantryProfileGap] {
        PantryProfileResolver.gaps(receipts: receipts, items: receiptItems, profiles: pantryProfiles)
    }

    /// 模型估出来的档案批量写入。
    ///
    /// **绝不覆盖用户手填的**：估算再准也只是常识推断，用户照着包装抄的才是实测值。
    /// 返回真正写进去的条数，好让界面说清楚「认出来几个」。
    @discardableResult
    func applyEstimatedProfiles(_ estimated: [PantryProfile]) -> Int {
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
        if applied > 0 { saveSnapshot() }
        return applied
    }

    // MARK: - 冰箱库存

    /// 冰箱里有什么（按采购时间倒序）。生鲜之外的默认不列，见 `PantryPerishability`。
    func pantryStockBatches(includeNonPerishable: Bool = false, asOf: Date = .now) -> [PantryStockBatch] {
        PantryStockCalculator.batches(
            receipts: receipts, items: receiptItems, records: pantryStockRecords,
            profiles: pantryProfiles, asOf: asOf, includeNonPerishable: includeNonPerishable
        )
    }

    /// 记下某一批货的结局。同一批重复确认就更新。
    func upsertPantryStockRecord(_ record: PantryStockRecord) {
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
        guard pantryStockRecords.contains(where: { $0.receiptItemId == receiptItemId }) else { return }
        pantryStockRecords.removeAll { $0.receiptItemId == receiptItemId }
        saveSnapshot()
    }

    /// 左滑「吃完了」：当场记一条零浪费的确认，不开浮层。
    func markPantryBatchFinished(_ batch: PantryStockBatch, at date: Date = Date()) {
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
        let pending = pantryPresumedFinished
        guard !pending.isEmpty else { return 0 }
        for batch in pending {
            guard let finishedAt = batch.projectedFinishAt else { continue }
            pantryStockRecords.append(
                PantryStockRecord(receiptItemId: batch.id, finishedAt: finishedAt, wastedFraction: 0)
            )
        }
        saveSnapshot()
        return pending.count
    }

    /// 个人浪费率——攒够样本才给，见 `PantryStockCalculator.wasteRate`。
    func pantryWasteRate(asOf: Date = .now) -> Double? {
        PantryStockCalculator.wasteRate(batches: pantryStockBatches(includeNonPerishable: true, asOf: asOf))
    }

    // MARK: - 定期账单

    func upsertRecurringBill(_ bill: RecurringBill) {
        if let index = recurringBills.firstIndex(where: { $0.id == bill.id }) {
            recurringBills[index] = bill
        } else {
            recurringBills.append(bill)
        }
        saveSnapshot()
    }

    @discardableResult
    func deleteRecurringBill(id billId: UUID) -> Bool {
        guard recurringBills.contains(where: { $0.id == billId }) else { return false }
        recurringBills.removeAll { $0.id == billId }
        pendingRecurringAmountEntries.removeAll { $0.billId == billId }
        saveSnapshot()
        return true
    }

    /// 把到期的定期账单补进账本。固定金额直接入账；浮动金额只生成待填条目，
    /// 绝不拿上一期的数填。新增的 Receipt / 待填条目和推进后的水位线同一次保存。
    @discardableResult
    func generateDueRecurringBills(now: Date = .now, calendar: Calendar = .current) -> Int {
        var created = 0
        var newReceipts: [Receipt] = []
        var newItems: [ReceiptItem] = []
        var newShares: [ItemShare] = []
        var newPending: [PendingRecurringAmountEntry] = []

        for index in recurringBills.indices {
            var bill = recurringBills[index]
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
        saveSnapshot()
        return created
    }

    @discardableResult
    func fillPendingRecurringAmount(entryId: UUID, amountMinor: Int) -> Bool {
        guard amountMinor > 0,
              let entryIndex = pendingRecurringAmountEntries.firstIndex(where: { $0.id == entryId })
        else { return false }

        let entry = pendingRecurringAmountEntries[entryIndex]
        guard let bill = recurringBills.first(where: { $0.id == entry.billId }) else { return false }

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
        saveSnapshot()
        return true
    }

    /// Replaces the entire ledger with an imported backup snapshot, applying the
    /// same legacy-balance migration as a fresh launch from disk, then persists.
    /// This wholesale overwrite is irreversible — callers must confirm first.
    func replaceLedger(with snapshot: LedgerSnapshot) {
        let migratedBalanceBasis = Self.migratedBalanceBasis(from: snapshot)
        selfPerson = snapshot.selfPerson
        people = snapshot.people
        balanceBasis = migratedBalanceBasis
        settlements = snapshot.settlements
        receipts = snapshot.receipts
        receiptItems = snapshot.receiptItems
        itemShares = snapshot.itemShares
        pantryProfiles = snapshot.pantryProfiles
        pantryStockRecords = snapshot.pantryStockRecords
        recurringBills = snapshot.recurringBills
        pendingRecurringAmountEntries = snapshot.pendingRecurringAmountEntries
        recalculateBalances()
        saveSnapshot()
    }

    private func saveSnapshot() {
        storage?.saveSnapshot(currentSnapshot)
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
