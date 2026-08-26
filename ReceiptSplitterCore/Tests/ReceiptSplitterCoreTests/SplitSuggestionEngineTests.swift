import XCTest
@testable import ReceiptSplitterCore

final class SplitSuggestionEngineTests: XCTestCase {
    private let alice = Person(id: UUID(), name: "Alice", themeColorHex: "#FF3B30", isSelf: false, createdAt: Date(timeIntervalSince1970: 1))
    private let bob = Person(id: UUID(), name: "Bob", themeColorHex: "#34C759", isSelf: false, createdAt: Date(timeIntervalSince1970: 2))
    private lazy var carol = Person(id: UUID(), name: "Carol", themeColorHex: "#5C96B1", isSelf: false, createdAt: Date(timeIntervalSince1970: 3))

    // MARK: - 出建议

    /// 连着两周咖啡都是 Alice 一个人的，第三周就该直接预填成 Alice。
    func testRepeatedConsistentSplitBecomesASuggestion() throws {
        let history = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice, bob]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice, bob]) }
            .build()
        let items = [item("咖啡"), item("面包")]

        let suggestions = SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history)

        let coffee = try XCTUnwrap(suggestions[items[0].id])
        XCTAssertEqual(coffee.personIds, [alice.id])
        XCTAssertEqual(coffee.agreeingOccurrences, 2)
        XCTAssertEqual(suggestions[items[1].id]?.personIds, [alice.id, bob.id])
    }

    /// 名字只差大小写和空格（OCR 抖动），仍要认成同一件东西。
    func testItemMatchingIgnoresCaseAndWhitespace() {
        let history = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("Whole  Milk", owners: [bob]).item("鸡蛋", owners: [alice, bob]) }
            .receipt(daysAgo: 7) { $0.item("WHOLE MILK", owners: [bob]).item("鸡蛋", owners: [alice, bob]) }
            .build()
        let items = [item("whole milk"), item("鸡蛋")]

        let suggestions = SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history)

        XCTAssertEqual(suggestions[items[0].id]?.personIds, [bob.id])
    }

    /// 只认最近 3 次：更早的旧习惯不该把现在的一致口径搅黄。
    func testOnlyTheMostRecentOccurrencesCount() {
        let history = HistoryBuilder()
            .receipt(daysAgo: 60) { $0.item("咖啡", owners: [alice, bob]).item("面包", owners: [alice, bob]) }
            .receipt(daysAgo: 21) { $0.item("咖啡", owners: [bob]).item("面包", owners: [alice, bob]) }
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [bob]).item("面包", owners: [alice, bob]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [bob]).item("面包", owners: [alice, bob]) }
            .build()
        let items = [item("咖啡"), item("面包")]

        let suggestions = SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history)

        XCTAssertEqual(suggestions[items[0].id]?.personIds, [bob.id], "最近三次都是 Bob，60 天前那次不算数")
    }

    /// 一张票里可以只有一部分项目有建议，其余项目原样交给均摊。
    func testUnknownItemsSimplyGetNoSuggestion() {
        let history = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice, bob]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice, bob]) }
            .build()
        let items = [item("咖啡"), item("第一次买的酸奶")]

        let suggestions = SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history)

        XCTAssertEqual(suggestions[items[0].id]?.personIds, [alice.id])
        XCTAssertNil(suggestions[items[1].id])
    }

    // MARK: - 不出建议的边界

    /// 只出现过一次的不算习惯。
    func testASingleOccurrenceIsNotEnough() {
        let history = HistoryBuilder()
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice, bob]) }
            .build()
        let items = [item("咖啡")]

        XCTAssertTrue(SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history).isEmpty)
    }

    /// 历史上分法本来就摇摆的，不猜。
    func testInconsistentHistoryProducesNoSuggestion() {
        let history = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice, bob]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [bob]).item("面包", owners: [alice, bob]) }
            .build()
        let items = [item("咖啡"), item("面包")]

        let suggestions = SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history)

        XCTAssertNil(suggestions[items[0].id], "上次 Bob、上上次 Alice，这件东西本来就没定数")
        XCTAssertNotNil(suggestions[items[1].id])
    }

    /// 记忆里的承担人今晚没来 —— 绝不能把不在场的人拉回来分钱。
    func testHistoryIsIgnoredWhenARememberedOwnerIsNotParticipating() {
        let history = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [alice, carol]).item("面包", owners: [alice]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [alice, carol]).item("面包", owners: [alice]) }
            .build()
        let items = [item("咖啡"), item("面包")]

        let suggestions = SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history)

        XCTAssertNil(suggestions[items[0].id], "Carol 不在本次参与人里，这条记录不适用")
        XCTAssertEqual(suggestions[items[1].id]?.personIds, [alice.id])
    }

    /// 预填不能架空用户刚做的选择：Bob 明明被选进来了，结果一项都不承担，
    /// 那就整张票退回均摊。
    func testSuggestionsAreDroppedWhenAParticipantWouldOweNothing() {
        let history = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice]) }
            .build()
        let items = [item("咖啡"), item("面包")]

        XCTAssertTrue(
            SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history).isEmpty,
            "用户刚把 Bob 勾进来，记忆和当下的选择冲突时以当下为准"
        )
        XCTAssertFalse(
            SplitSuggestionEngine.suggestions(for: items, participants: [alice], history: history).isEmpty,
            "只有 Alice 参与时，同一份记忆是成立的"
        )
    }

    /// 有一项没建议（走均摊）就足以让每个参与人都有份，覆盖规则不该误伤这种票。
    func testCoverageRuleAllowsMixedReceiptsWhereSomeItemsFallBackToEqualSplit() {
        let history = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice]) }
            .build()
        let items = [item("咖啡"), item("第一次买的酸奶")]

        let suggestions = SplitSuggestionEngine.suggestions(for: items, participants: [alice, bob], history: history)

        XCTAssertEqual(suggestions[items[0].id]?.personIds, [alice.id])
        XCTAssertNil(suggestions[items[1].id], "酸奶均摊，Bob 有份，覆盖成立")
    }

    /// 重新编辑一张票时，不能拿它自己的旧分法当"历史"自我印证。
    func testTheReceiptBeingEditedIsExcludedFromItsOwnHistory() {
        let builder = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice, bob]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [alice]).item("面包", owners: [alice, bob]) }
        let history = builder.build()
        let items = [item("咖啡")]

        let suggestions = SplitSuggestionEngine.suggestions(
            for: items,
            participants: [alice, bob],
            history: history,
            excludingReceiptId: builder.receiptIds[1]
        )

        XCTAssertNil(suggestions[items[0].id], "剩下的一次证据不够")
    }

    func testEmptyHistoryAndEmptyParticipantsAreHandled() {
        let items = [item("咖啡")]
        XCTAssertTrue(SplitSuggestionEngine.suggestions(for: items, participants: [alice], history: .empty).isEmpty)

        let history = HistoryBuilder()
            .receipt(daysAgo: 14) { $0.item("咖啡", owners: [alice]) }
            .receipt(daysAgo: 7) { $0.item("咖啡", owners: [alice]) }
            .build()
        XCTAssertTrue(SplitSuggestionEngine.suggestions(for: items, participants: [], history: history).isEmpty)
    }

    // MARK: - Fixtures

    private func item(_ name: String, amountMinor: Int = 500) -> ReceiptItem {
        ReceiptItem(id: UUID(), receiptId: UUID(), name: name, quantity: 1, amountMinor: amountMinor, sourceLineReference: nil)
    }

    /// 攒一段历史账本：`.receipt(daysAgo:)` 一张票，票里 `.item(_:owners:)` 若干项。
    private final class HistoryBuilder {
        private(set) var receiptIds: [UUID] = []
        private var receipts: [Receipt] = []
        private var items: [ReceiptItem] = []
        private var shares: [ItemShare] = []
        private let now = Date(timeIntervalSince1970: 1_800_000_000)

        @discardableResult
        func receipt(daysAgo: Int, _ build: (ReceiptBuilder) -> Void) -> HistoryBuilder {
            let receiptId = UUID()
            let date = now.addingTimeInterval(-Double(daysAgo) * 86_400)
            let builder = ReceiptBuilder(receiptId: receiptId)
            build(builder)
            receipts.append(
                Receipt(
                    id: receiptId,
                    merchantName: "Market",
                    date: date,
                    currency: .usd,
                    payerPersonId: UUID(),
                    source: .photo,
                    rawTotalMinor: builder.items.reduce(0) { $0 + $1.amountMinor },
                    taxMinor: 0,
                    tipMinor: 0,
                    discountMinor: 0,
                    rawOCRLayout: nil,
                    createdAt: date,
                    updatedAt: date
                )
            )
            receiptIds.append(receiptId)
            items.append(contentsOf: builder.items)
            shares.append(contentsOf: builder.shares)
            return self
        }

        func build() -> SplitHistory {
            SplitHistory(receipts: receipts, items: items, shares: shares)
        }
    }

    private final class ReceiptBuilder {
        let receiptId: UUID
        private(set) var items: [ReceiptItem] = []
        private(set) var shares: [ItemShare] = []

        init(receiptId: UUID) {
            self.receiptId = receiptId
        }

        @discardableResult
        func item(_ name: String, owners: [Person], amountMinor: Int = 500) -> ReceiptBuilder {
            let item = ReceiptItem(id: UUID(), receiptId: receiptId, name: name, quantity: 1, amountMinor: amountMinor, sourceLineReference: nil)
            items.append(item)
            shares.append(contentsOf: SplitAllocator.equalSplit(itemId: item.id, amountMinor: amountMinor, people: owners))
            return self
        }
    }
}
