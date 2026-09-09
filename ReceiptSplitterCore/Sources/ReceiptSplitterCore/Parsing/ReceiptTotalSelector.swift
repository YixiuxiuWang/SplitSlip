import Foundation

/// Chooses a receipt total reported by independently parsed chunks.
///
/// The selector intentionally knows nothing about items, tax, discounts, or the
/// receipt equation. A candidate earns confidence only from a matching amount
/// printed on a labelled row inside the chunk that reported it.
public enum ReceiptTotalSelector {
    /// A chunk's reported total and the 1-based rows owned by that chunk.
    public struct Candidate: Equatable, Sendable {
        public let valueMinor: Int
        public let ownedRowRange: ClosedRange<Int>

        public init(valueMinor: Int, ownedRowRange: ClosedRange<Int>) {
            self.valueMinor = valueMinor
            self.ownedRowRange = ownedRowRange
        }
    }

    public enum LabelKind: Equatable, Sendable {
        /// A receipt-level summary such as `Total:` or `Balance Due`.
        case explicitTotal
        /// A payment copy such as `AMOUNT:` or `Payment:`.
        case payment

        fileprivate var priority: Int {
            switch self {
            case .explicitTotal: 2
            case .payment: 1
            }
        }
    }

    public struct LabelEvidence: Equatable, Sendable {
        public let kind: LabelKind
        public let rowNumber: Int
        public let rowText: String

        fileprivate init(kind: LabelKind, rowNumber: Int, rowText: String) {
            self.kind = kind
            self.rowNumber = rowNumber
            self.rowText = rowText
        }
    }

    public enum Reason: Equatable, Sendable {
        case noPositiveCandidate
        case singlePositiveValue
        case candidatesAgree
        case preferredLabel(LabelEvidence)
        /// `labelKind == nil` means the conflicting candidates had no matching
        /// labelled row. Otherwise the strongest candidates had the same label
        /// grade, so choosing either value would be an unsupported guess.
        case conflictingCandidates(labelKind: LabelKind?, valuesMinor: [Int])
    }

    public struct Decision: Equatable, Sendable {
        public let selectedValueMinor: Int?
        public let reason: Reason

        fileprivate init(selectedValueMinor: Int?, reason: Reason) {
            self.selectedValueMinor = selectedValueMinor
            self.reason = reason
        }
    }

    /// Selects by printed label evidence, never by whether a value balances the
    /// receipt. Conflicting candidates at the same evidence grade stay unresolved.
    public static func select(composedRows: [String], candidates: [Candidate]) -> Decision {
        // 分片解析器只上报它自己算出来的总额，票面那行 `Total:` 未必在里面。
        // 2026-09-08 实测：一张 Great Wall 的票 OCR 把 `Total: 81.85` 读得完全正确，
        // 却因为没有任何分片提名 8185，选择器只能在 [5316] 里挑，报出 $53.16。
        //
        // 印刷的总额行是票面最直接的证据——比任何一个分片自己加出来的数都硬。
        // 所以给它参选资格。**只认精确命中的标签**：`Total:` 算，读坏成 `lotal:` 不算。
        // 猜标签是另一回事，那条路更容易把错值扶上位。
        let printedCandidates = printedExplicitTotalCandidates(in: composedRows)
        let positiveCandidates = (candidates + printedCandidates).filter { $0.valueMinor > 0 }
        guard !positiveCandidates.isEmpty else {
            return Decision(selectedValueMinor: nil, reason: .noPositiveCandidate)
        }

        let allValues = sortedValues(in: positiveCandidates)
        if allValues.count == 1 {
            return Decision(
                selectedValueMinor: allValues[0],
                reason: positiveCandidates.count == 1 ? .singlePositiveValue : .candidatesAgree
            )
        }

        let evaluated = positiveCandidates.map { candidate in
            (candidate: candidate, evidence: bestEvidence(for: candidate, composedRows: composedRows))
        }
        let strongestPriority = evaluated.map { $0.evidence?.kind.priority ?? 0 }.max() ?? 0
        let strongest = evaluated.filter { ($0.evidence?.kind.priority ?? 0) == strongestPriority }
        let strongestValues = Array(Set(strongest.map { $0.candidate.valueMinor })).sorted()

        guard strongestPriority > 0 else {
            return Decision(
                selectedValueMinor: nil,
                reason: .conflictingCandidates(labelKind: nil, valuesMinor: strongestValues)
            )
        }
        guard strongestValues.count == 1,
              let winningEvidence = strongest.first(where: {
                  $0.candidate.valueMinor == strongestValues[0] && $0.evidence != nil
              })?.evidence else {
            return Decision(
                selectedValueMinor: nil,
                reason: .conflictingCandidates(
                    labelKind: strongest.first?.evidence?.kind,
                    valuesMinor: strongestValues
                )
            )
        }

        return Decision(
            selectedValueMinor: strongestValues[0],
            reason: .preferredLabel(winningEvidence)
        )
    }

    private static let explicitTotalKeywords = [
        "grand total", "balance due", "total due", "amount due", "order total", "net total", "total amount",
        "total", "合计", "合計", "总计", "總計", "总额", "總額", "应付", "應付"
    ]

    /// Totals that summarize a component rather than the amount payable.
    private static let nonPayableTotalKeywords = [
        "subtotal", "sub total", "sub-total", "item total", "items total", "tax total", "total tax",
        "savings total", "total savings", "discount total", "total discount", "you saved", "小计", "小計"
    ]

    private static let paymentKeywords = [
        "amount", "payment", "paid", "tender", "card charge", "cash", "credit", "debit", "visa", "mastercard",
        "master card", "amex", "付款", "支付", "实付", "實付"
    ]

    private static func sortedValues(in candidates: [Candidate]) -> [Int] {
        Array(Set(candidates.map(\.valueMinor))).sorted()
    }

    private static func bestEvidence(for candidate: Candidate, composedRows: [String]) -> LabelEvidence? {
        let lowerBound = max(1, candidate.ownedRowRange.lowerBound)
        let upperBound = min(composedRows.count, candidate.ownedRowRange.upperBound)
        guard lowerBound <= upperBound else { return nil }

        var best: LabelEvidence?
        for rowNumber in lowerBound...upperBound {
            let rowText = composedRows[rowNumber - 1]
            guard amountMinors(in: rowText).contains(candidate.valueMinor),
                  let kind = labelKind(in: rowText) else { continue }

            let evidence = LabelEvidence(kind: kind, rowNumber: rowNumber, rowText: rowText)
            if best == nil || kind.priority > best!.kind.priority {
                best = evidence
            }
        }
        return best
    }

    private static func labelKind(in rowText: String) -> LabelKind? {
        let lowercased = rowText.lowercased()
        let isNonPayableTotal = nonPayableTotalKeywords.contains {
            containsLabelKeyword($0, in: lowercased)
        }
        if !isNonPayableTotal,
           explicitTotalKeywords.contains(where: { containsLabelKeyword($0, in: lowercased) }) {
            return .explicitTotal
        }
        if paymentKeywords.contains(where: { containsLabelKeyword($0, in: lowercased) }) {
            return .payment
        }
        return nil
    }

    /// Uses word boundaries for Latin keywords so `total` does not match
    /// `subtotal`. CJK labels are matched as phrases, like the CRV keyword table.
    private static func containsLabelKeyword(_ keyword: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: keyword, range: searchStart..<text.endIndex) {
            let startsWithLatinLetter = keyword.first.map(isASCIILetter) ?? false
            let endsWithLatinLetter = keyword.last.map(isASCIILetter) ?? false
            let beforeIsBoundary = !startsWithLatinLetter || range.lowerBound == text.startIndex ||
                !isASCIILetter(text[text.index(before: range.lowerBound)])
            let afterIsBoundary = !endsWithLatinLetter || range.upperBound == text.endIndex ||
                !isASCIILetter(text[range.upperBound])
            if beforeIsBoundary && afterIsBoundary {
                return true
            }
            searchStart = range.upperBound
        }
        return false
    }

    private static func isASCIILetter(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else {
            return false
        }
        return (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
    }

    /// Extracts visibly printed decimal money tokens. Dot and comma decimal
    /// separators are accepted, but malformed OCR such as `$65,5a` is not
    /// promoted into evidence.
    /// 票面上被标成「总额」的行印着的金额，包装成候选。
    private static func printedExplicitTotalCandidates(in composedRows: [String]) -> [Candidate] {
        composedRows.enumerated().flatMap { offset, rowText -> [Candidate] in
            guard labelKind(in: rowText) == .explicitTotal else { return [] }
            let rowNumber = offset + 1
            return amountMinors(in: rowText)
                .filter { $0 > 0 }
                .sorted()
                .map { Candidate(valueMinor: $0, ownedRowRange: rowNumber...rowNumber) }
        }
    }

    private static func amountMinors(in text: String) -> Set<Int> {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?<![0-9])([0-9]{1,3}(?:,[0-9]{3})*|[0-9]+)([.,])([0-9]{2})(?![0-9])"#
        ) else { return [] }

        let fullRange = NSRange(text.startIndex..., in: text)
        let amounts = regex.matches(in: text, range: fullRange).compactMap { match -> Int? in
            guard let wholeRange = Range(match.range(at: 1), in: text),
                  let fractionRange = Range(match.range(at: 3), in: text),
                  let whole = Int(text[wholeRange].replacingOccurrences(of: ",", with: "")),
                  let fraction = Int(text[fractionRange]),
                  whole <= (Int.max - fraction) / 100 else { return nil }
            return whole * 100 + fraction
        }
        return Set(amounts)
    }
}
