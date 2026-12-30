import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class SplitMatrixViewModel {
    let receipt: Receipt?
    let items: [ReceiptItem]
    let currency: Currency
    let isEditingExistingReceipt: Bool
    // Only the existing local split editor has a set (possibly empty).
    private var localAdjustmentIDs: Set<UUID>?
    var people: [Person]
    private(set) var shares: [ItemShare] = []
    /// 开局就按历史分法预填、且分法和"全员均摊"不一样的项目。用户一动这一行就
    /// 划掉（提示的是"这行没人碰过"，动过之后再挂着就是噪音了）。
    private(set) var suggestedItemIds: Set<UUID> = []

    /// 涂抹期间冻结住的列。手指按下去那一刻是几列、分别是谁，松手之前就一直是。
    private var frozenActivePeople: [Person]?
    /// 涂抹期间攒下的"这一项的预填提示该划掉了"，松手才统一生效。
    private var pendingSuggestionClears: Set<UUID> = []

    var activePeople: [Person] {
        frozenActivePeople ?? people.filter { isParticipantActive($0) }
    }

    /// 开始一次涂抹。中途某个人被取消到一份都不剩时会退出 `activePeople`，网格当场
    /// 少一列、重排——手指底下就换成了另一个人，继续拖会把没打算动的人一路刷掉。
    /// 整个涂抹过程锁住列布局，松手再放开。
    func beginPaintSession() {
        frozenActivePeople = people.filter { isParticipantActive($0) }
        pendingSuggestionClears = []
    }

    func endPaintSession() {
        frozenActivePeople = nil
        suggestedItemIds.subtract(pendingSuggestionClears)
        pendingSuggestionClears = []
    }

    private var isPainting: Bool {
        frozenActivePeople != nil
    }

    /// 分账页顶部的提示条。预填是替用户做金钱归属的判断，必须说出来让人复核。
    var suggestionSummary: String? {
        guard !suggestedItemIds.isEmpty else { return nil }
        return "已按最近几次的分法预填 \(suggestedItemIds.count) 项，请核对"
    }

    func isPrefilledFromHistory(_ item: ReceiptItem) -> Bool {
        suggestedItemIds.contains(item.id)
    }

    init(items: [ReceiptItem], people: [Person], currency: Currency = .usd) {
        self.receipt = nil
        self.items = items
        self.people = people
        self.currency = currency
        self.isEditingExistingReceipt = false
        self.shares = Self.defaultShares(receiptItems: items, people: people)
    }

    /// - Parameter history: 已入账的分账记录。买惯了的东西会按最近的分法预填，
    ///   其余项目照旧按参与人均摊。边界（几次算习惯、什么时候不敢猜）都在
    ///   `SplitSuggestionEngine` 里，这里只负责把建议摊成 ItemShare。
    init(
        parsedReceipt: ParsedReceipt,
        payer: Person,
        people: [Person],
        source: ReceiptSource,
        defaultParticipants: [Person]? = nil,
        history: SplitHistory = .empty,
        receiptId: UUID = UUID(),
        desktopRevision: Int? = nil
    ) {
        let now = Date()
        let receipt = Receipt(
            id: receiptId,
            merchantName: parsedReceipt.merchantName,
            date: Self.dateFormatter.date(from: parsedReceipt.dateISO8601) ?? now,
            currency: parsedReceipt.currency,
            payerPersonId: payer.id,
            source: source,
            // 补录的小费不在票面上，但要一起分摊：并进 tip 和总额，
            // customTip 留作出处，重新编辑时再拆回去。
            rawTotalMinor: parsedReceipt.payableTotalMinor,
            taxMinor: parsedReceipt.taxMinor,
            tipMinor: parsedReceipt.payableTipMinor,
            discountMinor: parsedReceipt.discountMinor,
            rawOCRLayout: nil,
            createdAt: now,
            updatedAt: now,
            category: parsedReceipt.category,
            customTip: parsedReceipt.customTip,
            rawTextLines: parsedReceipt.rawTextLines,
            desktopRevision: desktopRevision
        )

        self.receipt = receipt
        let receiptItems = parsedReceipt.items.map { item in
            ReceiptItem(
                id: UUID(),
                receiptId: receiptId,
                name: ReceiptItemNameLocalizer.displayName(for: item.name, sourceLine: item.sourceLine),
                quantity: item.quantity,
                amountMinor: item.amountMinor,
                sourceLineReference: item.sourceLine,
                taxMinor: item.taxMinor,
                crvMinor: item.crvMinor,
                weight: item.weight
            )
        }

        self.people = people
        self.items = receiptItems
        self.currency = parsedReceipt.currency
        self.isEditingExistingReceipt = false
        let defaultParticipantIds = Set((defaultParticipants ?? []).map(\.id))
        let selected = people.filter { defaultParticipantIds.contains($0.id) }
        let participants = selected.isEmpty ? people : selected
        let suggestions = SplitSuggestionEngine.suggestions(
            for: receiptItems,
            participants: participants,
            history: history
        )
        self.shares = Self.prefilledShares(
            receiptItems: receiptItems,
            participants: participants,
            suggestions: suggestions
        )
        // 只标注和"全员均摊"不同的预填。分法本来就等于均摊的项目挂个"按上次"
        // 全是噪音，会把真正需要复核的那几行淹掉。
        let participantIds = Set(participants.map(\.id))
        self.suggestedItemIds = Set(
            suggestions.values.filter { $0.personIds != participantIds }.map(\.itemId)
        )
    }

    init(
        parsedReceipt: ParsedReceipt,
        payer: Person,
        people: [Person],
        source: ReceiptSource,
        existingReceipt: Receipt,
        existingItems: [ReceiptItem],
        existingShares: [ItemShare],
        /// 校对页每一行携带的身份（`ReceiptReviewViewModel.itemRowIdentifiers`）。
        /// 保留下来的行带的是原 ReceiptItem 的 id，新增的行带的是新造的 UUID。
        itemRowIdentifiers: [UUID]
    ) {
        let now = Date()
        let receipt = Receipt(
            id: existingReceipt.id,
            merchantName: parsedReceipt.merchantName,
            date: Self.dateFormatter.date(from: parsedReceipt.dateISO8601) ?? existingReceipt.date,
            currency: parsedReceipt.currency,
            payerPersonId: payer.id,
            source: existingReceipt.source,
            rawTotalMinor: parsedReceipt.payableTotalMinor,
            taxMinor: parsedReceipt.taxMinor,
            tipMinor: parsedReceipt.payableTipMinor,
            discountMinor: parsedReceipt.discountMinor,
            rawOCRLayout: existingReceipt.rawOCRLayout,
            createdAt: existingReceipt.createdAt,
            updatedAt: now,
            category: parsedReceipt.category,
            customTip: parsedReceipt.customTip,
            // 重新校对时 parsedReceipt 是从已存的 Receipt 重建的，原文跟着一起回来；
            // 万一没带（手工加的行），退回已存的那份，别把原文洗掉。
            rawTextLines: parsedReceipt.rawTextLines ?? existingReceipt.rawTextLines,
            desktopRevision: existingReceipt.desktopRevision
        )
        // 认行不认下标：删掉中间某项后 parsedReceipt.items 会整体前移，按下标配对
        // 会让每一行认领上一项的 id 和承担人，静默把钱记到别人头上。
        let reusedItemIDs = Self.reusedItemIDs(
            itemRowIdentifiers: itemRowIdentifiers,
            existingItems: existingItems,
            rowCount: parsedReceipt.items.count
        )
        let receiptItems = parsedReceipt.items.enumerated().map { index, item in
            ReceiptItem(
                id: reusedItemIDs[index] ?? UUID(),
                receiptId: existingReceipt.id,
                name: ReceiptItemNameLocalizer.displayName(for: item.name, sourceLine: item.sourceLine),
                quantity: item.quantity,
                amountMinor: item.amountMinor,
                sourceLineReference: item.sourceLine,
                taxMinor: item.taxMinor,
                crvMinor: item.crvMinor,
                weight: item.weight
            )
        }

        self.receipt = receipt
        self.items = receiptItems
        self.people = people
        self.currency = parsedReceipt.currency
        self.isEditingExistingReceipt = true
        self.shares = Self.rebalancedExistingShares(
            receiptItems: receiptItems,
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
        if receipt.desktopRevision == nil {
            localAdjustmentIDs = Set(receiptItems.filter(LedgerBackup.isReceiptAdjustmentItem).map(\.id))
        }
    }

    func isFixedAdjustment(_ item: ReceiptItem) -> Bool {
        localAdjustmentIDs?.contains(item.id) == true
    }

    private var editableItems: [ReceiptItem] {
        guard let localAdjustmentIDs, !localAdjustmentIDs.isEmpty else { return items }
        return items.filter { !isFixedAdjustment($0) }
    }

    func saveIssue(in ledger: LedgerViewModel) -> String? {
        let missing = "每个项目至少选择一个承担人"
        guard let receipt, !items.isEmpty else { return missing }
        if localAdjustmentIDs != nil {
            guard ledger.hasReceiptMembers(receipt, shares: shares) else {
                return "付款人或分摊人已不在账本里，请重新选择。"
            }
            do {
                try LedgerBackup.checkFishReceipt(receipt, items: items, shares: shares)
            } catch {
                return "请核对每件商品的分摊金额和小票总额。"
            }
        }
        let assigned = Set(shares.map(\.receiptItemId))
        return editableItems.allSatisfy { assigned.contains($0.id) } ? nil : missing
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
        guard !isFixedAdjustment(item), people.contains(where: { $0.id == person.id }),
              items.contains(where: { $0.id == item.id }) else { return }

        let existingIndex = shares.firstIndex { $0.receiptItemId == item.id && $0.personId == person.id }
        if isSelected {
            guard existingIndex == nil else { return }
            shares.append(ItemShare(id: UUID(), receiptItemId: item.id, personId: person.id, amountMinor: 0, isManualOverride: false))
        } else {
            guard let existingIndex else { return }
            shares.remove(at: existingIndex)
        }
        // 涂抹途中先别划掉预填提示：那条横幅在网格上方，最后一条提示消失时整块
        // 布局会往上跳 60 多 pt，手指没动却换了一行，后面一路刷的都是别人的格子。
        // 攒到松手再统一生效。
        if isPainting {
            pendingSuggestionClears.insert(item.id)
        } else {
            suggestedItemIds.remove(item.id)
        }
        rebalance(item: item)
    }

    /// "全部均摊"：把预填一次性推平回当前参与人均摊。预填猜错时的退路，一下到底，
    /// 省得用户一行行点回去。
    func applyEqualSplitToAllItems() {
        let participants = activePeople
        guard !participants.isEmpty else { return }
        let history = shares.filter { localAdjustmentIDs?.contains($0.receiptItemId) == true }
        shares = history + Self.defaultShares(receiptItems: editableItems, people: participants)
        suggestedItemIds.removeAll()
    }

    func toggleAllItems(for person: Person) {
        let isSelectedInAllItems = isParticipatingInAllItems(person: person)
        guard !(isSelectedInAllItems && activePeople.count <= 1) else { return }

        let shouldSelect = !isSelectedInAllItems
        for item in editableItems {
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
        !items.isEmpty && editableItems.allSatisfy { item in
            isParticipating(person: person, in: item)
        }
    }

    func isParticipantActive(_ person: Person) -> Bool {
        shares.contains { $0.personId == person.id && localAdjustmentIDs?.contains($0.receiptItemId) != true }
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
        guard !isFixedAdjustment(item),
              shares.contains(where: { $0.receiptItemId == item.id && $0.personId == person.id }) else { return false }
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return false }
        guard amountMinor <= item.amountMinor else { return false }

        let originalShares = shares
        shares = SplitAllocator.applyManualAmount(itemId: item.id, personId: person.id, amountMinor: amountMinor, existing: shares)
        guard rebalanceNonManualShares(for: item) else {
            shares = originalShares
            return false
        }
        suggestedItemIds.remove(item.id)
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

    /// 每一行沿用它自己那一项原来的 id；新增的行（身份不在 existingItems 里）
    /// 拿 nil，由调用方新造。同一个 id 只认领一次，免得错乱的输入写出两条同 id
    /// 的项目。
    private static func reusedItemIDs(
        itemRowIdentifiers: [UUID],
        existingItems: [ReceiptItem],
        rowCount: Int
    ) -> [UUID?] {
        let existingItemIDs = Set(existingItems.map(\.id))
        var claimedIDs: Set<UUID> = []
        return (0..<rowCount).map { index -> UUID? in
            guard itemRowIdentifiers.indices.contains(index) else { return nil }
            let rowID = itemRowIdentifiers[index]
            guard existingItemIDs.contains(rowID), claimedIDs.insert(rowID).inserted else { return nil }
            return rowID
        }
    }

    /// 承担人按项目身份继承（id 已经在上面认回来了），金额则按改后的项目金额
    /// 重新等分。新增的行没有旧分账，留空让用户自己选——保存按钮会拦住没人
    /// 承担的项，不会静默写盘。
    private static func rebalancedExistingShares(
        receiptItems: [ReceiptItem],
        existingShares: [ItemShare],
        people: [Person]
    ) -> [ItemShare] {
        receiptItems.flatMap { item -> [ItemShare] in
            let existingItemShares = existingShares.filter { $0.receiptItemId == item.id }
            guard !existingItemShares.isEmpty else { return [] }

            // 手填过的份额是用户明确指定的钱，重新编辑一次账单不能把它推平回均摊。
            // 只有剩下那部分才按新价格重分——和 rebalanceNonManualShares 同一套规矩。
            let manualShares = existingItemShares.filter(\.isManualOverride)
            let manualTotal = manualShares.reduce(0) { $0 + $1.amountMinor }
            let nonManualPeople = people.filter { person in
                existingItemShares.contains { $0.personId == person.id && !$0.isManualOverride }
            }

            // 项目金额被改小到装不下手填的份额时，手填值已经失去意义，整项退回等分。
            guard manualTotal <= item.amountMinor else {
                let selectedPeople = people.filter { person in
                    existingItemShares.contains { $0.personId == person.id }
                }
                return SplitAllocator.equalSplit(itemId: item.id, amountMinor: item.amountMinor, people: selectedPeople)
            }

            let remainingMinor = item.amountMinor - manualTotal
            let rebalanced = SplitAllocator.equalSplit(
                itemId: item.id,
                amountMinor: remainingMinor,
                people: nonManualPeople
            )
            return manualShares + rebalanced
        }
    }

    /// 有建议的项目按记住的承担人分，其余项目按参与人均摊。金额一律用本次的价格
    /// 现算——历史里那笔钱是上次的价，跟过来只会是错的。
    private static func prefilledShares(
        receiptItems: [ReceiptItem],
        participants: [Person],
        suggestions: [UUID: SplitSuggestion]
    ) -> [ItemShare] {
        receiptItems.flatMap { item in
            let owners = suggestions[item.id].map { suggestion in
                participants.filter { suggestion.personIds.contains($0.id) }
            } ?? participants
            return SplitAllocator.equalSplit(itemId: item.id, amountMinor: item.amountMinor, people: owners)
        }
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
