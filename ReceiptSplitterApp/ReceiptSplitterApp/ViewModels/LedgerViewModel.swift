import Foundation
import Observation
import ReceiptSplitterCore

struct CurrencyBalanceTotals: Equatable, Sendable {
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
}

@Observable
final class LedgerViewModel {
    let selfPerson: Person
    var people: [Person]
    private(set) var settlements: [Settlement]
    private let initialBalances: [UUID: CurrencyBalanceTotals]
    private(set) var balances: [UUID: CurrencyBalanceTotals]

    init(
        selfPerson: Person = Person(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "我",
            themeColorHex: "#007AFF",
            isSelf: true,
            createdAt: Date(timeIntervalSince1970: 0)
        ),
        people: [Person]? = nil,
        initialBalances: [UUID: CurrencyBalanceTotals]? = nil,
        settlements: [Settlement] = []
    ) {
        let seededPeople = people ?? [
            Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
            Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
        ]

        self.selfPerson = selfPerson
        self.people = seededPeople
        self.initialBalances = initialBalances ?? Dictionary(uniqueKeysWithValues: seededPeople.map { person in
            (person.id, person.name == "Alice" ? CurrencyBalanceTotals(usd: 4420, rmb: 0) : CurrencyBalanceTotals(usd: 8420, rmb: 0))
        })
        self.settlements = settlements
        self.balances = self.initialBalances
        recalculateBalances()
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
        return settlement
    }

    private func recalculateBalances() {
        let initial = initialBalances.flatMap { personId, totals in
            [
                PersonCurrencyBalance(personId: personId, currency: .usd, netMinor: totals.usd),
                PersonCurrencyBalance(personId: personId, currency: .rmb, netMinor: totals.rmb)
            ]
        }
        let appliedBalances = LedgerCalculator.applySettlements(initial: initial, settlements: settlements, selfPersonId: selfPerson.id)
        var nextBalances = initialBalances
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
    }
}
