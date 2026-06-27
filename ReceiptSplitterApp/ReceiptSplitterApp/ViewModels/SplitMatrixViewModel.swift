import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class SplitMatrixViewModel {
    let receipt: Receipt?
    let items: [ReceiptItem]
    let currency: Currency
    let isEditingExistingReceipt: Bool
    var people: [Person]
    private(set) var shares: [ItemShare] = []

    var activePeople: [Person] {
        people.filter { isParticipantActive($0) }
    }

    init(items: [ReceiptItem], people: [Person], currency: Currency = .usd) {
        self.receipt = nil
        self.items = items
        self.people = people
        self.currency = currency
        self.isEditingExistingReceipt = false
        self.shares = Self.defaultShares(receiptItems: items, people: people)
    }

    init(parsedReceipt: ParsedReceipt, payer: Person, people: [Person], source: ReceiptSource, defaultParticipants: [Person]? = nil) {
        let receiptId = UUID()
        let now = Date()
        let receipt = Receipt(
            id: receiptId,
            merchantName: parsedReceipt.merchantName,
            date: Self.dateFormatter.date(from: parsedReceipt.dateISO8601) ?? now,
            currency: parsedReceipt.currency,
            payerPersonId: payer.id,
            source: source,
            rawTotalMinor: parsedReceipt.totalMinor,
            taxMinor: parsedReceipt.taxMinor,
            tipMinor: parsedReceipt.tipMinor,
            discountMinor: parsedReceipt.discountMinor,
            rawOCRLayout: nil,
            createdAt: now,
            updatedAt: now,
            category: parsedReceipt.category
        )

        self.receipt = receipt
        let receiptItems = parsedReceipt.items.map { item in
            ReceiptItem(
                id: UUID(),
                receiptId: receiptId,
                name: ReceiptItemNameLocalizer.displayName(for: item.name, sourceLine: item.sourceLine),
                quantity: item.quantity,
                amountMinor: item.amountMinor,
                sourceLineReference: item.sourceLine
            )
        }

        self.people = people
        self.items = receiptItems
        self.currency = parsedReceipt.currency
        self.isEditingExistingReceipt = false
        let defaultParticipantIds = Set((defaultParticipants ?? []).map(\.id))
        let participants = people.filter { defaultParticipantIds.contains($0.id) }
        self.shares = Self.defaultShares(receiptItems: receiptItems, people: participants.isEmpty ? people : participants)
    }

    init(
        parsedReceipt: ParsedReceipt,
        payer: Person,
        people: [Person],
        source: ReceiptSource,
        existingReceipt: Receipt,
        existingItems: [ReceiptItem],
        existingShares: [ItemShare]
    ) {
        let now = Date()
        let receipt = Receipt(
            id: existingReceipt.id,
            merchantName: parsedReceipt.merchantName,
            date: Self.dateFormatter.date(from: parsedReceipt.dateISO8601) ?? existingReceipt.date,
            currency: parsedReceipt.currency,
            payerPersonId: payer.id,
            source: existingReceipt.source,
            rawTotalMinor: parsedReceipt.totalMinor,
            taxMinor: parsedReceipt.taxMinor,
            tipMinor: parsedReceipt.tipMinor,
            discountMinor: parsedReceipt.discountMinor,
            rawOCRLayout: existingReceipt.rawOCRLayout,
            createdAt: existingReceipt.createdAt,
            updatedAt: now,
            category: parsedReceipt.category
        )
        let receiptItems = parsedReceipt.items.enumerated().map { index, item in
            ReceiptItem(
                id: existingItems.indices.contains(index) ? existingItems[index].id : UUID(),
                receiptId: existingReceipt.id,
                name: ReceiptItemNameLocalizer.displayName(for: item.name, sourceLine: item.sourceLine),
                quantity: item.quantity,
                amountMinor: item.amountMinor,
                sourceLineReference: item.sourceLine
            )
        }

        self.receipt = receipt
        self.items = receiptItems
        self.people = people
        self.currency = parsedReceipt.currency
        self.isEditingExistingReceipt = true
        self.shares = Self.rebalancedExistingShares(
            receiptItems: receiptItems,
            existingItems: existingItems,
            existingShares: existingShares,
            people: people
        )
    }

    init(receipt: Receipt, allItems: [ReceiptItem], allShares: [ItemShare], people: [Person]) {
        let receiptItems = allItems.filter { $0.receiptId == receipt.id }
        let receiptItemIds = Set(receiptItems.map(\.id))

        self.receipt = receipt
        self.items = receiptItems
        self.shares = allShares.filter { receiptItemIds.contains($0.receiptItemId) }
        self.people = people
        self.currency = receipt.currency
        self.isEditingExistingReceipt = true
    }

    func addPerson(_ person: Person) {
        guard !people.contains(where: { $0.id == person.id }) else { return }
        people.append(person)
        for item in items {
            setParticipation(person: person, for: item, isSelected: true)
        }
    }

    func toggle(person: Person, for item: ReceiptItem) {
        setParticipation(person: person, for: item, isSelected: shareAmount(itemId: item.id, personId: person.id) == nil)
    }

    func setParticipation(person: Person, for item: ReceiptItem, isSelected: Bool) {
        guard people.contains(where: { $0.id == person.id }),
              items.contains(where: { $0.id == item.id }) else { return }

        let existingIndex = shares.firstIndex { $0.receiptItemId == item.id && $0.personId == person.id }
        if isSelected {
            guard existingIndex == nil else { return }
            shares.append(ItemShare(id: UUID(), receiptItemId: item.id, personId: person.id, amountMinor: 0, isManualOverride: false))
        } else {
            guard let existingIndex else { return }
            shares.remove(at: existingIndex)
        }
        rebalance(item: item)
    }

    func toggleAllItems(for person: Person) {
        let isSelectedInAllItems = items.allSatisfy { item in
            shareAmount(itemId: item.id, personId: person.id) != nil
        }
        guard !(isSelectedInAllItems && activePeople.count <= 1) else { return }

        let shouldSelect = !isSelectedInAllItems
        for item in items {
            setParticipation(person: person, for: item, isSelected: shouldSelect)
        }
    }

    func shareAmount(itemId: UUID, personId: UUID) -> Int? {
        shares.first { $0.receiptItemId == itemId && $0.personId == personId }?.amountMinor
    }

    func isParticipating(person: Person, in item: ReceiptItem) -> Bool {
        shareAmount(itemId: item.id, personId: person.id) != nil
    }

    func isParticipatingInAllItems(person: Person) -> Bool {
        !items.isEmpty && items.allSatisfy { item in
            isParticipating(person: person, in: item)
        }
    }

    func isParticipantActive(_ person: Person) -> Bool {
        shares.contains { $0.personId == person.id }
    }

    func toggleParticipant(_ person: Person) {
        guard people.contains(where: { $0.id == person.id }) else { return }

        if isParticipantActive(person) {
            guard activePeople.count > 1 else { return }
            for item in items {
                setParticipation(person: person, for: item, isSelected: false)
            }
        } else {
            for item in items {
                setParticipation(person: person, for: item, isSelected: true)
            }
        }
    }

    func itemAmountDisplayString(for item: ReceiptItem) -> String {
        Money(minorUnits: item.amountMinor, currency: currency).displayString
    }

    func itemOriginalText(for item: ReceiptItem) -> String? {
        guard let sourceLine = item.sourceLineReference?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sourceLine.isEmpty,
              sourceLine != item.name else {
            return nil
        }
        return sourceLine
    }

    func shareAmountDisplayString(itemId: UUID, personId: UUID) -> String? {
        guard let amount = shareAmount(itemId: itemId, personId: personId) else { return nil }
        return Money(minorUnits: amount, currency: currency).displayString
    }

    func updateManualShareAmount(item: ReceiptItem, person: Person, text: String) -> Bool {
        guard shares.contains(where: { $0.receiptItemId == item.id && $0.personId == person.id }) else { return false }
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return false }
        guard amountMinor <= item.amountMinor else { return false }

        let originalShares = shares
        shares = SplitAllocator.applyManualAmount(itemId: item.id, personId: person.id, amountMinor: amountMinor, existing: shares)
        guard rebalanceNonManualShares(for: item) else {
            shares = originalShares
            return false
        }
        return true
    }

    func totalShareAmount(for personId: UUID) -> Int {
        if let receipt {
            return LedgerCalculator.responsibilities(
                for: receipt,
                receiptItems: items,
                itemShares: shares,
                people: people
            )[personId] ?? 0
        }

        return shares
            .filter { $0.personId == personId }
            .reduce(0) { $0 + $1.amountMinor }
    }

    private func rebalance(item: ReceiptItem) {
        let selectedPeople = people.filter { person in
            shares.contains { $0.receiptItemId == item.id && $0.personId == person.id }
        }
        let newShares = SplitAllocator.equalSplit(itemId: item.id, amountMinor: item.amountMinor, people: selectedPeople)
        shares.removeAll { $0.receiptItemId == item.id }
        shares.append(contentsOf: newShares)
    }

    private func rebalanceNonManualShares(for item: ReceiptItem) -> Bool {
        let itemShares = shares.filter { $0.receiptItemId == item.id }
        let manualShares = itemShares.filter(\.isManualOverride)
        let manualTotal = manualShares.reduce(0) { $0 + $1.amountMinor }
        guard manualTotal <= item.amountMinor else { return false }

        let nonManualPeople = people.filter { person in
            itemShares.contains { share in
                share.personId == person.id && !share.isManualOverride
            }
        }
        let remainingMinor = item.amountMinor - manualTotal
        guard !nonManualPeople.isEmpty || remainingMinor == 0 else { return false }

        let nonManualShares = SplitAllocator.equalSplit(itemId: item.id, amountMinor: remainingMinor, people: nonManualPeople)
        shares.removeAll { $0.receiptItemId == item.id }
        shares.append(contentsOf: manualShares + nonManualShares)
        return true
    }

    private static func rebalancedExistingShares(
        receiptItems: [ReceiptItem],
        existingItems: [ReceiptItem],
        existingShares: [ItemShare],
        people: [Person]
    ) -> [ItemShare] {
        var nextShares: [ItemShare] = []
        for (index, item) in receiptItems.enumerated() {
            guard existingItems.indices.contains(index) else { continue }
            let existingItem = existingItems[index]
            let existingItemShares = existingShares.filter { $0.receiptItemId == existingItem.id }
            let selectedPeople = people.filter { person in
                existingItemShares.contains { $0.personId == person.id }
            }
            nextShares.append(contentsOf: SplitAllocator.equalSplit(itemId: item.id, amountMinor: item.amountMinor, people: selectedPeople))
        }
        return nextShares
    }

    private static func defaultShares(receiptItems: [ReceiptItem], people: [Person]) -> [ItemShare] {
        receiptItems.flatMap { item in
            SplitAllocator.equalSplit(itemId: item.id, amountMinor: item.amountMinor, people: people)
        }
    }

    private static func parseMinorUnits(from text: String) -> Int? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")

        guard !normalized.isEmpty, !normalized.hasPrefix("-") else { return nil }
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }

        let wholePart = String(parts[0])
        let fractionPart = parts.count == 2 ? String(parts[1]) : ""
        guard wholePart.isEmpty || wholePart.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else { return nil }
        guard fractionPart.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else { return nil }
        guard fractionPart.count <= 2 else { return nil }

        let whole = wholePart.isEmpty ? 0 : Int(wholePart)
        guard let whole else { return nil }
        let paddedFraction = fractionPart.padding(toLength: 2, withPad: "0", startingAt: 0)
        let minor = paddedFraction.isEmpty ? 0 : Int(paddedFraction)
        guard let minor else { return nil }
        guard whole <= (Int.max - minor) / 100 else { return nil }
        return whole * 100 + minor
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
