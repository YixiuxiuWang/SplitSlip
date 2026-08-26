import Foundation

public struct PersonCurrencyBalance: Equatable, Sendable {
    public let personId: UUID
    public let currency: Currency
    public let netMinor: Int

    public init(personId: UUID, currency: Currency, netMinor: Int) {
        self.personId = personId
        self.currency = currency
        self.netMinor = netMinor
    }
}

public struct ResponsibilityLineItem: Equatable, Sendable {
    public let itemId: UUID
    public let name: String
    public let amountMinor: Int

    public init(itemId: UUID, name: String, amountMinor: Int) {
        self.itemId = itemId
        self.name = name
        self.amountMinor = amountMinor
    }
}

/// One person's share of a single receipt, broken down into the items they were
/// assigned plus their prorated cut of tax/tip/discount. `totalMinor` equals the
/// magnitude this receipt contributes to that person's balance in `receiptBalances`.
public struct ReceiptResponsibilityBreakdown: Equatable, Sendable {
    public let personId: UUID
    public let lineItems: [ResponsibilityLineItem]
    public let adjustmentMinor: Int

    public init(personId: UUID, lineItems: [ResponsibilityLineItem], adjustmentMinor: Int) {
        self.personId = personId
        self.lineItems = lineItems
        self.adjustmentMinor = adjustmentMinor
    }

    public var itemsSubtotalMinor: Int {
        lineItems.reduce(0) { $0 + $1.amountMinor }
    }

    public var totalMinor: Int {
        itemsSubtotalMinor + adjustmentMinor
    }
}

public enum LedgerCalculator {
    public static func responsibilities(
        for receipt: Receipt,
        receiptItems: [ReceiptItem],
        itemShares: [ItemShare],
        people: [Person]
    ) -> [UUID: Int] {
        let sharesByItemId = Dictionary(grouping: itemShares, by: \.receiptItemId)
        let peopleById = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
        let scopedItems = receiptItems.filter { $0.receiptId == receipt.id }
        let baseResponsibilities = itemResponsibilities(
            receiptItems: scopedItems,
            sharesByItemId: sharesByItemId
        )
        return responsibilitiesByApplyingReceiptAdjustments(
            to: baseResponsibilities,
            receipt: receipt,
            peopleById: peopleById
        )
    }

    public static func receiptBalances(
        receipts: [Receipt],
        receiptItems: [ReceiptItem],
        itemShares: [ItemShare],
        people: [Person],
        selfPersonId: UUID
    ) -> [PersonCurrencyBalance] {
        var balances: [BalanceKey: Int] = [:]
        let itemsByReceiptId = Dictionary(grouping: receiptItems, by: \.receiptId)
        let sharesByItemId = Dictionary(grouping: itemShares, by: \.receiptItemId)
        let peopleById = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })

        for receipt in receipts {
            let scopedItems = itemsByReceiptId[receipt.id, default: []]
            let baseResponsibilities = itemResponsibilities(
                receiptItems: scopedItems,
                sharesByItemId: sharesByItemId
            )
            let responsibilities = responsibilitiesByApplyingReceiptAdjustments(
                to: baseResponsibilities,
                receipt: receipt,
                peopleById: peopleById
            )

            if receipt.payerPersonId == selfPersonId {
                for (personId, amountMinor) in responsibilities where personId != selfPersonId && amountMinor != 0 {
                    balances[BalanceKey(personId: personId, currency: receipt.currency), default: 0] += amountMinor
                }
            } else {
                let selfResponsibilityMinor = responsibilities[selfPersonId] ?? 0
                if selfResponsibilityMinor != 0 {
                    balances[BalanceKey(personId: receipt.payerPersonId, currency: receipt.currency), default: 0] -= selfResponsibilityMinor
                }
            }
        }

        return sortedBalances(from: balances)
    }

    /// Total amount a person is responsible for across receipts, including their
    /// proportional share of tax/tip/discount, regardless of who paid.
    /// Pass `interval` to limit to receipts whose date falls in [start, end).
    public static func personSpendTotals(
        personId: UUID,
        receipts: [Receipt],
        receiptItems: [ReceiptItem],
        itemShares: [ItemShare],
        people: [Person],
        in interval: DateInterval? = nil
    ) -> [Currency: Int] {
        let itemsByReceiptId = Dictionary(grouping: receiptItems, by: \.receiptId)
        let sharesByItemId = Dictionary(grouping: itemShares, by: \.receiptItemId)
        let peopleById = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })

        var totals: [Currency: Int] = [:]
        for receipt in receipts {
            if let interval {
                guard receipt.date >= interval.start, receipt.date < interval.end else { continue }
            }
            let scopedItems = itemsByReceiptId[receipt.id, default: []]
            let baseResponsibilities = itemResponsibilities(
                receiptItems: scopedItems,
                sharesByItemId: sharesByItemId
            )
            let responsibilities = responsibilitiesByApplyingReceiptAdjustments(
                to: baseResponsibilities,
                receipt: receipt,
                peopleById: peopleById
            )
            let spendMinor = responsibilities[personId] ?? 0
            if spendMinor != 0 {
                totals[receipt.currency, default: 0] += spendMinor
            }
        }
        return totals
    }

    public static func applySettlements(
        initial: [PersonCurrencyBalance],
        settlements: [Settlement],
        selfPersonId: UUID
    ) -> [PersonCurrencyBalance] {
        var balances: [BalanceKey: Int] = [:]
        for balance in initial {
            let key = BalanceKey(personId: balance.personId, currency: balance.currency)
            balances[key, default: 0] += balance.netMinor
        }

        for settlement in settlements {
            if settlement.toPersonId == selfPersonId {
                let key = BalanceKey(personId: settlement.fromPersonId, currency: settlement.currency)
                balances[key, default: 0] -= settlement.amountMinor
            } else if settlement.fromPersonId == selfPersonId {
                let key = BalanceKey(personId: settlement.toPersonId, currency: settlement.currency)
                balances[key, default: 0] += settlement.amountMinor
            }
        }

        return sortedBalances(from: balances)
    }

    /// Itemized breakdown of what `personId` owes for a single receipt: each item
    /// they were assigned, plus a single `adjustmentMinor` line for their prorated
    /// share of tax/tip/discount. The sum matches that person's responsibility for
    /// the receipt, so it reconciles with the net amount shown in the ledger.
    public static func responsibilityBreakdown(
        personId: UUID,
        receipt: Receipt,
        receiptItems: [ReceiptItem],
        itemShares: [ItemShare],
        people: [Person]
    ) -> ReceiptResponsibilityBreakdown {
        let itemsForReceipt = receiptItems.filter { $0.receiptId == receipt.id }
        let sharesByItemId = Dictionary(grouping: itemShares, by: \.receiptItemId)
        let peopleById = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })

        var lineItems: [ResponsibilityLineItem] = []
        for item in itemsForReceipt where !isReceiptAdjustmentItem(item) {
            let shareMinor = sharesByItemId[item.id, default: []]
                .filter { $0.personId == personId }
                .reduce(0) { $0 + $1.amountMinor }
            guard shareMinor != 0 else { continue }
            lineItems.append(ResponsibilityLineItem(itemId: item.id, name: item.name, amountMinor: shareMinor))
        }

        let baseResponsibilities = itemResponsibilities(receiptItems: itemsForReceipt, sharesByItemId: sharesByItemId)
        let responsibilities = responsibilitiesByApplyingReceiptAdjustments(
            to: baseResponsibilities,
            receipt: receipt,
            peopleById: peopleById
        )
        let totalMinor = responsibilities[personId] ?? 0
        let itemsSubtotalMinor = lineItems.reduce(0) { $0 + $1.amountMinor }

        return ReceiptResponsibilityBreakdown(
            personId: personId,
            lineItems: lineItems,
            adjustmentMinor: totalMinor - itemsSubtotalMinor
        )
    }

    private static func itemResponsibilities(
        receiptItems: [ReceiptItem],
        sharesByItemId: [UUID: [ItemShare]]
    ) -> [UUID: Int] {
        var responsibilities: [UUID: Int] = [:]
        for item in receiptItems where !isReceiptAdjustmentItem(item) {
            // Attributed tax and CRV are already folded into the item's amount
            // (item.taxMinor/crvMinor are display metadata), so shares carry them.
            let shares = sharesByItemId[item.id, default: []]
            for share in shares {
                responsibilities[share.personId, default: 0] += share.amountMinor
            }
        }
        return responsibilities
    }

    private static func responsibilitiesByApplyingReceiptAdjustments(
        to baseResponsibilities: [UUID: Int],
        receipt: Receipt,
        peopleById: [UUID: Person]
    ) -> [UUID: Int] {
        // Only unattributed tax reaches receipt.taxMinor; it is spread
        // proportionally along with tip/discount.
        let adjustmentMinor = receipt.taxMinor + receipt.tipMinor - receipt.discountMinor
        guard adjustmentMinor != 0 else { return baseResponsibilities }

        let positiveResponsibilities = baseResponsibilities.filter { $0.value > 0 }
        let subtotalMinor = positiveResponsibilities.values.reduce(0, +)
        // 没有可按比例分摊的消费额（项目金额全是 0，票上只有小费/税费），但钱是
        // 实实在在付出去的：均摊给参与这张票的人，而不是让它凭空消失。
        guard subtotalMinor > 0 else {
            return responsibilitiesBySplittingEvenly(
                adjustmentMinor,
                among: baseResponsibilities,
                receipt: receipt,
                peopleById: peopleById
            )
        }

        var adjustedResponsibilities = baseResponsibilities
        var allocatedMinor = 0
        for (personId, baseMinor) in positiveResponsibilities {
            let adjustmentShareMinor = adjustmentMinor * baseMinor / subtotalMinor
            adjustedResponsibilities[personId, default: 0] += adjustmentShareMinor
            allocatedMinor += adjustmentShareMinor
        }

        let remainderMinor = adjustmentMinor - allocatedMinor
        if remainderMinor != 0,
           let recipientId = adjustmentRemainderRecipient(
            responsibilities: positiveResponsibilities,
            payerPersonId: receipt.payerPersonId,
            peopleById: peopleById
           ) {
            adjustedResponsibilities[recipientId, default: 0] += remainderMinor
        }

        return adjustedResponsibilities
    }

    /// 均摊兜底：参与人取"这张票上有分账行的人"（金额为 0 也算参与）。
    /// 一个人都没有时确实无处可摊，只能原样返回。
    private static func responsibilitiesBySplittingEvenly(
        _ adjustmentMinor: Int,
        among baseResponsibilities: [UUID: Int],
        receipt: Receipt,
        peopleById: [UUID: Person]
    ) -> [UUID: Int] {
        guard !baseResponsibilities.isEmpty else { return baseResponsibilities }

        var adjustedResponsibilities = baseResponsibilities
        let shareMinor = adjustmentMinor / baseResponsibilities.count
        var allocatedMinor = 0
        for personId in baseResponsibilities.keys {
            adjustedResponsibilities[personId, default: 0] += shareMinor
            allocatedMinor += shareMinor
        }

        let remainderMinor = adjustmentMinor - allocatedMinor
        if remainderMinor != 0,
           let recipientId = adjustmentRemainderRecipient(
            responsibilities: baseResponsibilities,
            payerPersonId: receipt.payerPersonId,
            peopleById: peopleById
           ) {
            adjustedResponsibilities[recipientId, default: 0] += remainderMinor
        }
        return adjustedResponsibilities
    }

    private static func adjustmentRemainderRecipient(
        responsibilities: [UUID: Int],
        payerPersonId: UUID,
        peopleById: [UUID: Person]
    ) -> UUID? {
        guard let largestResponsibility = responsibilities.values.max() else { return nil }
        let tiedPersonIds = responsibilities
            .filter { $0.value == largestResponsibility }
            .map(\.key)

        if tiedPersonIds.contains(payerPersonId) {
            return payerPersonId
        }

        return tiedPersonIds.sorted { lhs, rhs in
            let lhsCreatedAt = peopleById[lhs]?.createdAt ?? .distantFuture
            let rhsCreatedAt = peopleById[rhs]?.createdAt ?? .distantFuture
            if lhsCreatedAt != rhsCreatedAt {
                return lhsCreatedAt < rhsCreatedAt
            }
            return lhs.uuidString < rhs.uuidString
        }.first
    }

    private static func isReceiptAdjustmentItem(_ item: ReceiptItem) -> Bool {
        if item.sourceLineReference == "taxMinor" || item.sourceLineReference == "tipMinor" || item.sourceLineReference == "discountMinor" {
            return true
        }
        return item.name == "税费" || item.name == "小费" || item.name == "小费/费用" || item.name == "优惠 / Coupon"
    }

    private static func sortedBalances(from balances: [BalanceKey: Int]) -> [PersonCurrencyBalance] {
        balances
            .map { PersonCurrencyBalance(personId: $0.key.personId, currency: $0.key.currency, netMinor: $0.value) }
            .sorted { lhs, rhs in
                if lhs.currency.rawValue == rhs.currency.rawValue {
                    return lhs.personId.uuidString < rhs.personId.uuidString
                }
                return lhs.currency.rawValue < rhs.currency.rawValue
            }
    }
}

private struct BalanceKey: Hashable {
    let personId: UUID
    let currency: Currency
}
