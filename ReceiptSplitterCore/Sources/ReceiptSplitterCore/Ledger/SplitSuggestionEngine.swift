import Foundation

/// 一条"按上次的分法"的建议：这件东西该由谁承担。
///
/// 只记人、不记钱。同一件东西每周价格都在变，能迁移的只有"谁吃了它"；金额一律
/// 按本次的价格重新等分，历史上那笔手动改过的金额不会跟着跑过来。
public struct SplitSuggestion: Equatable, Sendable {
    public let itemId: UUID
    /// 建议的承担人。保证非空，且一定是本次参与人的子集。
    public let personIds: Set<UUID>
    /// 支持这条建议的历史次数（这几次的承担人完全一致）。
    public let agreeingOccurrences: Int
    /// 最近一次这么分是哪张票的日期，用来向用户交代来历。
    public let lastSplitDate: Date

    public init(itemId: UUID, personIds: Set<UUID>, agreeingOccurrences: Int, lastSplitDate: Date) {
        self.itemId = itemId
        self.personIds = personIds
        self.agreeingOccurrences = agreeingOccurrences
        self.lastSplitDate = lastSplitDate
    }
}

/// 建议引擎查阅的历史账本切片（已入账的票、项目、分账）。
public struct SplitHistory: Sendable {
    public let receipts: [Receipt]
    public let items: [ReceiptItem]
    public let shares: [ItemShare]

    public init(receipts: [Receipt], items: [ReceiptItem], shares: [ItemShare]) {
        self.receipts = receipts
        self.items = items
        self.shares = shares
    }

    public static let empty = SplitHistory(receipts: [], items: [], shares: [])
}

/// 每周买的东西大同小异，分法也大同小异。这里把"上次这件东西是谁承担的"翻出来，
/// 让分账页开局就是一张已经分好的草稿，用户只需要复核。
///
/// 预填是在替用户做金钱归属的判断，所以宁可少猜。只有下面几条同时成立才出建议：
///
/// 1. **有据可依**：这件东西在历史里至少出现过 `minimumAgreeingOccurrences` 次。
///    一次是偶然，两次才算习惯。
/// 2. **口径一致**：只看最近 `evidenceWindow` 次，且这几次的承担人必须完全相同。
///    有一次不一样就说明这件东西本来就没定数，交给用户自己点。
/// 3. **人还在场**：历史上的承担人必须全都在本次参与人里。少了谁就说明这条记录
///    不适用于今天这顿（那个人没来），绝不能把不在场的人拉回来分钱。
/// 4. **不架空用户的选择**：如果预填结果会让某个"本次参与人"一项都不承担，那就
///    整张票放弃预填、退回均摊——用户刚刚亲手勾选了这个人，记忆和当下的选择冲突
///    时以当下为准。
///
/// 任何一条不成立就回落到现有的"选中的人均摊所有项目"。回落是逐项的：一张票里
/// 完全可以三项按上次预填、其余均摊（第 4 条除外，那是整票开关）。
public enum SplitSuggestionEngine {
    /// 至少要有这么多次一致的历史，才敢替用户预填。
    public static let minimumAgreeingOccurrences = 2
    /// 只采信最近这几次。更早的记录多半是过时的习惯（室友搬走了、口味变了）。
    public static let evidenceWindow = 3

    /// 返回 itemId → 建议。没有建议的项目不出现在结果里，调用方对它们照旧均摊。
    /// - Parameter excludingReceiptId: 重新编辑某张票时把它自己排除掉，免得
    ///   拿自己的旧分法当"历史证据"自我印证。
    public static func suggestions(
        for items: [ReceiptItem],
        participants: [Person],
        history: SplitHistory,
        excludingReceiptId: UUID? = nil
    ) -> [UUID: SplitSuggestion] {
        let participantIds = Set(participants.map(\.id))
        guard !participantIds.isEmpty, !items.isEmpty else { return [:] }

        let occurrencesByKey = pastOccurrencesByItemKey(in: history, excludingReceiptId: excludingReceiptId)
        guard !occurrencesByKey.isEmpty else { return [:] }

        var suggestions: [UUID: SplitSuggestion] = [:]
        for item in items {
            let key = normalizedItemKey(item.name)
            guard !key.isEmpty, let occurrences = occurrencesByKey[key] else { continue }
            // 规则 3：承担人不全在场的记录直接跳过，不参与"最近几次"的取样。
            let applicable = occurrences.filter { $0.ownerIds.isSubset(of: participantIds) }.prefix(evidenceWindow)
            guard applicable.count >= minimumAgreeingOccurrences,
                  let latest = applicable.first,
                  applicable.allSatisfy({ $0.ownerIds == latest.ownerIds }) else { continue }
            suggestions[item.id] = SplitSuggestion(
                itemId: item.id,
                personIds: latest.ownerIds,
                agreeingOccurrences: applicable.count,
                lastSplitDate: latest.date
            )
        }

        guard coversEveryParticipant(suggestions, items: items, participantIds: participantIds) else { return [:] }
        return suggestions
    }

    /// 商品名归一化。历史项目和新票的项目都用的是翻译后的展示名，同一件商品的
    /// 译名来自同一份缓存，所以大小写 + 空白归一化足够把它们对上。
    public static func normalizedItemKey(_ name: String) -> String {
        name.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// 规则 4：预填后每个参与人都得至少承担一项。只要有项目没建议（那项默认全员
    /// 均摊），覆盖就自然成立。
    private static func coversEveryParticipant(
        _ suggestions: [UUID: SplitSuggestion],
        items: [ReceiptItem],
        participantIds: Set<UUID>
    ) -> Bool {
        guard !suggestions.isEmpty else { return true }
        if items.contains(where: { suggestions[$0.id] == nil }) { return true }
        let covered = suggestions.values.reduce(into: Set<UUID>()) { $0.formUnion($1.personIds) }
        return participantIds.isSubset(of: covered)
    }

    private struct PastOccurrence {
        let ownerIds: Set<UUID>
        let date: Date
        let recordedAt: Date
    }

    /// 按商品名归集历史承担人，每组按时间从新到旧排好。
    private static func pastOccurrencesByItemKey(
        in history: SplitHistory,
        excludingReceiptId: UUID?
    ) -> [String: [PastOccurrence]] {
        let receiptsById = Dictionary(history.receipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var ownerIdsByItemId: [UUID: Set<UUID>] = [:]
        for share in history.shares {
            ownerIdsByItemId[share.receiptItemId, default: []].insert(share.personId)
        }

        var occurrencesByKey: [String: [PastOccurrence]] = [:]
        for item in history.items {
            guard item.receiptId != excludingReceiptId,
                  let receipt = receiptsById[item.receiptId],
                  let ownerIds = ownerIdsByItemId[item.id],
                  !ownerIds.isEmpty else { continue }
            let key = normalizedItemKey(item.name)
            guard !key.isEmpty else { continue }
            occurrencesByKey[key, default: []].append(
                PastOccurrence(ownerIds: ownerIds, date: receipt.date, recordedAt: receipt.createdAt)
            )
        }

        for key in occurrencesByKey.keys {
            occurrencesByKey[key]?.sort {
                $0.date == $1.date ? $0.recordedAt > $1.recordedAt : $0.date > $1.date
            }
        }
        return occurrencesByKey
    }
}
