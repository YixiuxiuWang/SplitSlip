import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class SplitMatrixViewModel {
    let items: [ReceiptItem]
    let currency: Currency
    var people: [Person]
    private(set) var shares: [ItemShare] = []

    init(items: [ReceiptItem], people: [Person], currency: Currency = .usd) {
        self.items = items
        self.people = people
        self.currency = currency
    }

    func toggle(person: Person, for item: ReceiptItem) {
        if let index = shares.firstIndex(where: { $0.receiptItemId == item.id && $0.personId == person.id }) {
            shares.remove(at: index)
            rebalance(item: item)
        } else {
            shares.append(ItemShare(id: UUID(), receiptItemId: item.id, personId: person.id, amountMinor: 0, isManualOverride: false))
            rebalance(item: item)
        }
    }

    func shareAmount(itemId: UUID, personId: UUID) -> Int? {
        shares.first { $0.receiptItemId == itemId && $0.personId == personId }?.amountMinor
    }

    func itemAmountDisplayString(for item: ReceiptItem) -> String {
        Money(minorUnits: item.amountMinor, currency: currency).displayString
    }

    func shareAmountDisplayString(itemId: UUID, personId: UUID) -> String? {
        guard let amount = shareAmount(itemId: itemId, personId: personId) else { return nil }
        return Money(minorUnits: amount, currency: currency).displayString
    }

    private func rebalance(item: ReceiptItem) {
        let selectedPeople = people.filter { person in
            shares.contains { $0.receiptItemId == item.id && $0.personId == person.id }
        }
        let newShares = SplitAllocator.equalSplit(itemId: item.id, amountMinor: item.amountMinor, people: selectedPeople)
        shares.removeAll { $0.receiptItemId == item.id }
        shares.append(contentsOf: newShares)
    }
}
