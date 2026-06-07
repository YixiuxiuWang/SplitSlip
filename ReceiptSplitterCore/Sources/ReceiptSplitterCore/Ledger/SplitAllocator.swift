import Foundation

public enum SplitAllocator {
    public static func equalSplit(itemId: UUID, amountMinor: Int, people: [Person]) -> [ItemShare] {
        guard !people.isEmpty else { return [] }
        let sorted = people.sorted { $0.createdAt < $1.createdAt }
        let base = amountMinor / sorted.count
        var remainder = amountMinor % sorted.count
        return sorted.map { person in
            let extra = remainder > 0 ? 1 : 0
            if remainder > 0 { remainder -= 1 }
            return ItemShare(id: UUID(), receiptItemId: itemId, personId: person.id, amountMinor: base + extra, isManualOverride: false)
        }
    }

    public static func applyManualAmount(itemId: UUID, personId: UUID, amountMinor: Int, existing: [ItemShare]) -> [ItemShare] {
        existing.map { share in
            guard share.receiptItemId == itemId, share.personId == personId else { return share }
            return ItemShare(id: share.id, receiptItemId: itemId, personId: personId, amountMinor: amountMinor, isManualOverride: true)
        }
    }
}
