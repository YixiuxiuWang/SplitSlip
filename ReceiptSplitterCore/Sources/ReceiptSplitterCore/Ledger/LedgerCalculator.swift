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

public enum LedgerCalculator {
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

        return balances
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
