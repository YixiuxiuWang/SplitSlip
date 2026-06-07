import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class SplitMatrixViewModel {
    let items: [ReceiptItem]
    var people: [Person]
    private(set) var shares: [ItemShare] = []

    init(items: [ReceiptItem], people: [Person]) {
        self.items = items
        self.people = people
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

    private func rebalance(item: ReceiptItem) {
        let selectedPeople = people.filter { person in
            shares.contains { $0.receiptItemId == item.id && $0.personId == person.id }
        }
        let newShares = SplitAllocator.equalSplit(itemId: item.id, amountMinor: item.amountMinor, people: selectedPeople)
        shares.removeAll { $0.receiptItemId == item.id }
        shares.append(contentsOf: newShares)
    }
}
