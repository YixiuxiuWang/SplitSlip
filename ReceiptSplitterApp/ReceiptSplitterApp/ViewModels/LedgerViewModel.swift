import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class LedgerViewModel {
    var people: [Person] = [
        Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1)),
        Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
    ]

    var balances: [UUID: (usd: Int, rmb: Int)] = [:]

    init() {
        for person in people {
            balances[person.id] = person.name == "Alice" ? (4420, 0) : (8420, 0)
        }
    }
}
