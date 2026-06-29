import Foundation

public enum ParsedReceiptNormalizer {
    public static func applyReceiptLevelDiscountCandidates(_ receipt: ParsedReceipt) -> ParsedReceipt {
        var normalized = receipt
        normalized = correctingImplausiblyLargeTax(normalized)
        normalized = removingOffsetFeeDiscountPairIfItResolvesTotalMismatch(normalized)
        normalized = removingOffsettingFeeLinesIfTotalMatches(normalized)
        normalized = applyingAmountCandidatesIfNeeded(normalized)
        normalized = removingInformationalSavingsFromDiscountIfItResolvesTotalMismatch(normalized)
        normalized = removingRedundantDiscountIfItResolvesTotalMismatch(normalized)
        normalized = removingOffsettingFeeLinesIfTotalMatches(normalized)
        normalized = removingAccountedDiscountLinesIfTotalMatches(normalized)
        return normalized
    }

    public static func applyReceiptLevelDiscountCandidates(_ receipt: ParsedReceipt, ocrTextLines: [String]) -> ParsedReceipt {
        let existingUnassignedLines = Set(receipt.unassignedAmountLines)
        // Informational savings summaries and dropped fee lines (e.g. CA REDEMP
        // VA bottle deposits) are offered to the candidate search; they are only
        // applied when doing so makes the receipt total check out.
        let injectedCandidateLines = ocrTextLines.compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !existingUnassignedLines.contains(trimmed),
                  containsInformationalSavingsSummary(trimmed.lowercased()) || containsFeeKeyword(trimmed),
                  trailingAmountMinor(in: trimmed) != nil else { return nil }
            return trimmed
        }
        guard !injectedCandidateLines.isEmpty else {
            return applyReceiptLevelDiscountCandidates(receipt)
        }

        var augmented = receipt
        augmented.unassignedAmountLines.append(contentsOf: injectedCandidateLines)
        var normalized = applyReceiptLevelDiscountCandidates(augmented)
        let injectedLineSet = Set(injectedCandidateLines)
        normalized.unassignedAmountLines.removeAll { injectedLineSet.contains($0) }
        return normalized
    }

    private static func applyingAmountCandidatesIfNeeded(_ receipt: ParsedReceipt) -> ParsedReceipt {
        let candidates = discountCandidates(in: receipt) + feeCandidates(in: receipt)
        guard !candidates.isEmpty else { return receipt }

        let originalScore = validationScore(receipt)
        let searchCandidates = Array(candidates.prefix(12))
        var bestReceipt: ParsedReceipt?
        var bestScore = originalScore
        var bestCandidateCount = Int.max

        for mask in 1..<(1 << searchCandidates.count) {
            let selected = searchCandidates.enumerated().compactMap { offset, candidate in
                (mask & (1 << offset)) == 0 ? nil : candidate
            }
            let normalized = applying(selected, to: receipt)
            guard totalMatches(normalized) else { continue }

            let score = validationScore(normalized)
            if score < bestScore || (score == bestScore && selected.count < bestCandidateCount) {
                bestReceipt = normalized
                bestScore = score
                bestCandidateCount = selected.count
            }
        }

        return bestReceipt ?? receipt
    }

    /// Guards against the model copying a printed SUBTOTAL line into taxMinor: a
    /// real sales tax is never more than ~30% of the total. When a broken receipt
    /// has an implausibly large tax, the value is almost certainly the subtotal,
    /// so the real tax is `total - subtotal`; apply that when it lands in a sane
    /// tax range, otherwise drop the bogus value to 0 (and let the validator flag
    /// the remaining mismatch for review).
    private static func correctingImplausiblyLargeTax(_ receipt: ParsedReceipt) -> ParsedReceipt {
        guard receipt.totalMinor > 0, receipt.taxMinor > 0, !totalMatches(receipt) else { return receipt }
        // taxMinor > 30% of total.
        guard receipt.taxMinor * 10 > receipt.totalMinor * 3 else { return receipt }

        var normalized = receipt
        let recoveredTax = receipt.totalMinor - receipt.taxMinor
        // Accept the recovered tax only when it is a plausible rate (≤ 20% of total).
        if recoveredTax >= 0, recoveredTax * 5 <= receipt.totalMinor {
            normalized.taxMinor = recoveredTax
        } else {
            normalized.taxMinor = 0
        }
        return normalized
    }

    private static func removingOffsetFeeDiscountPairIfItResolvesTotalMismatch(_ receipt: ParsedReceipt) -> ParsedReceipt {
        guard receipt.discountMinor > 0, !totalMatches(receipt) else { return receipt }

        var withoutDiscount = receipt
        withoutDiscount.discountMinor = 0
        guard totalMatches(withoutDiscount) else { return receipt }

        let feeCandidates = unassignedFeeLineCandidates(in: receipt)
        let offsetCandidates = unassignedFeeDiscountLineCandidates(in: receipt)
        for feeCandidate in feeCandidates where feeCandidate.amountMinor == receipt.discountMinor {
            for offsetCandidate in offsetCandidates
            where offsetCandidate.amountMinor == receipt.discountMinor && offsetCandidate.index != feeCandidate.index {
                var normalized = withoutDiscount
                removeUnassignedLines([feeCandidate.index, offsetCandidate.index], from: &normalized)
                return normalized
            }
        }

        return receipt
    }

    private static func removingRedundantDiscountIfItResolvesTotalMismatch(_ receipt: ParsedReceipt) -> ParsedReceipt {
        guard receipt.discountMinor > 0, !totalMatches(receipt) else { return receipt }

        var normalized = receipt
        normalized.discountMinor = 0
        return totalMatches(normalized) ? normalized : receipt
    }

    private static func removingInformationalSavingsFromDiscountIfItResolvesTotalMismatch(_ receipt: ParsedReceipt) -> ParsedReceipt {
        guard receipt.discountMinor > 0, !totalMatches(receipt) else { return receipt }

        let neededDiscount = itemTotal(in: receipt) + receipt.taxMinor + receipt.tipMinor - receipt.totalMinor
        guard neededDiscount >= 0, neededDiscount < receipt.discountMinor else { return receipt }

        let excessDiscount = receipt.discountMinor - neededDiscount
        let candidates = Array(unassignedInformationalSavingsCandidates(in: receipt).prefix(12))
        guard !candidates.isEmpty else { return receipt }

        for mask in 1..<(1 << candidates.count) {
            let selected = candidates.enumerated().compactMap { offset, candidate in
                (mask & (1 << offset)) == 0 ? nil : candidate
            }
            guard selected.reduce(0, { $0 + $1.amountMinor }) == excessDiscount else { continue }

            var normalized = receipt
            normalized.discountMinor = neededDiscount
            removeUnassignedLines(selected.map(\.index), from: &normalized)
            guard totalMatches(normalized) else { continue }
            return normalized
        }

        return receipt
    }

    private static func removingAccountedDiscountLinesIfTotalMatches(_ receipt: ParsedReceipt) -> ParsedReceipt {
        guard receipt.discountMinor > 0, totalMatches(receipt) else { return receipt }

        let candidates = Array(unassignedDiscountLineCandidates(in: receipt).prefix(12))
        guard !candidates.isEmpty else { return receipt }

        for mask in 1..<(1 << candidates.count) {
            let selected = candidates.enumerated().compactMap { offset, candidate in
                (mask & (1 << offset)) == 0 ? nil : candidate
            }
            guard selected.reduce(0, { $0 + $1.amountMinor }) == receipt.discountMinor else { continue }

            var normalized = receipt
            removeUnassignedLines(selected.map(\.index), from: &normalized)
            return normalized
        }

        return receipt
    }

    private static func removingOffsettingFeeLinesIfTotalMatches(_ receipt: ParsedReceipt) -> ParsedReceipt {
        guard totalMatches(receipt) else { return receipt }

        let feeCandidates = unassignedFeeLineCandidates(in: receipt)
        let offsetCandidates = unassignedFeeDiscountLineCandidates(in: receipt)
        guard !feeCandidates.isEmpty, !offsetCandidates.isEmpty else { return receipt }

        var indexesToRemove = Set<Int>()
        var usedOffsetIndexes = Set<Int>()
        for feeCandidate in feeCandidates {
            guard !indexesToRemove.contains(feeCandidate.index) else { continue }
            guard let offsetCandidate = offsetCandidates.first(where: {
                $0.amountMinor == feeCandidate.amountMinor && !usedOffsetIndexes.contains($0.index)
            }) else {
                continue
            }
            indexesToRemove.insert(feeCandidate.index)
            indexesToRemove.insert(offsetCandidate.index)
            usedOffsetIndexes.insert(offsetCandidate.index)
        }

        guard !indexesToRemove.isEmpty else { return receipt }
        var normalized = receipt
        removeUnassignedLines(Array(indexesToRemove), from: &normalized)
        return normalized
    }

    private static func discountCandidates(in receipt: ParsedReceipt) -> [AmountCandidate] {
        var candidates: [AmountCandidate] = []

        for (index, item) in receipt.items.enumerated() {
            let text = "\(item.name) \(item.sourceLine)"
            let trailingAmount = trailingAmountMinor(in: item.sourceLine) ?? trailingAmountMinor(in: item.name)
            guard containsDiscountKeyword(text) || isKeywordlessNegativeDiscount(text: text, amount: trailingAmount) else { continue }

            let amount = item.amountMinor == 0 ? trailingAmount : item.amountMinor
            guard let amount, amount != 0 else { continue }
            candidates.append(AmountCandidate(source: .item(index), amountMinor: abs(amount), kind: .discount))
        }

        for (index, line) in receipt.unassignedAmountLines.enumerated() {
            guard let amount = trailingAmountMinor(in: line), amount != 0 else { continue }
            guard containsDiscountKeyword(line) || isKeywordlessNegativeDiscount(text: line, amount: amount) else { continue }
            candidates.append(AmountCandidate(source: .unassigned(index), amountMinor: abs(amount), kind: .discount))
        }

        return candidates
    }

    /// Instant-savings lines like Costco's "0000378935 / BEEF CHUCK 8.00-"
    /// carry no coupon keyword; a negative printed amount is the only signal.
    private static func isKeywordlessNegativeDiscount(text: String, amount: Int?) -> Bool {
        guard let amount, amount < 0 else { return false }
        let lowercased = text.lowercased()
        return !containsInformationalSavingsSummary(lowercased) && !containsFeeDiscountKeyword(lowercased)
    }

    private static func feeCandidates(in receipt: ParsedReceipt) -> [AmountCandidate] {
        var candidates: [AmountCandidate] = []

        for (index, item) in receipt.items.enumerated() {
            let text = "\(item.name) \(item.sourceLine)"
            guard containsFeeKeyword(text),
                  let amount = item.amountMinor == 0
                    ? trailingAmountMinor(in: item.sourceLine) ?? trailingAmountMinor(in: item.name)
                    : item.amountMinor,
                  amount > 0 else { continue }
            candidates.append(AmountCandidate(source: .item(index), amountMinor: amount, kind: .fee))
        }

        for candidate in unassignedFeeLineCandidates(in: receipt) {
            candidates.append(AmountCandidate(source: .unassigned(candidate.index), amountMinor: candidate.amountMinor, kind: .fee))
        }

        return candidates
    }

    private static func applying(_ candidates: [AmountCandidate], to receipt: ParsedReceipt) -> ParsedReceipt {
        var normalized = receipt
        for candidate in candidates {
            switch candidate.kind {
            case .discount:
                normalized.discountMinor += candidate.amountMinor
            case .fee:
                normalized.tipMinor += candidate.amountMinor
            }
        }

        let itemIndexes = candidates.compactMap { candidate -> Int? in
            guard case let .item(index) = candidate.source else { return nil }
            return index
        }
        for index in itemIndexes.sorted(by: >) where normalized.items.indices.contains(index) {
            normalized.items.remove(at: index)
        }

        let unassignedIndexes = candidates.compactMap { candidate -> Int? in
            guard case let .unassigned(index) = candidate.source else { return nil }
            return index
        }
        removeUnassignedLines(unassignedIndexes, from: &normalized)

        return normalized
    }

    private static func removeUnassignedLines(_ indexes: [Int], from receipt: inout ParsedReceipt) {
        for index in Set(indexes).sorted(by: >) where receipt.unassignedAmountLines.indices.contains(index) {
            receipt.unassignedAmountLines.remove(at: index)
        }
    }

    private static func totalMatches(_ receipt: ParsedReceipt) -> Bool {
        itemTotal(in: receipt) + receipt.taxMinor + receipt.tipMinor - receipt.discountMinor == receipt.totalMinor
    }

    private static func itemTotal(in receipt: ParsedReceipt) -> Int {
        receipt.items.reduce(0) { $0 + $1.amountMinor }
    }

    private static func validationScore(_ receipt: ParsedReceipt) -> Int {
        ParsedReceiptValidator.validate(receipt).count
    }

    private static func containsDiscountKeyword(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        guard !containsInformationalSavingsSummary(lowercased) else { return false }

        let phrases = [
            "coupon",
            "discount",
            "promotion",
            "promo",
            "reward",
            "rewards",
            "offer",
            "student discount",
            "student off",
            "college student",
            "employee discount",
            "employee off",
            "staff discount",
            "staff off",
            "senior discount",
            "senior off",
            "military discount",
            "military off",
            "teacher discount",
            "teacher off",
            "优惠券",
            "优惠",
            "折扣",
            "满减",
            "立减",
            "会员折扣"
        ]

        if phrases.contains(where: { lowercased.contains($0) }) {
            return true
        }
        return containsWord("off", in: lowercased)
    }

    private static func containsInformationalSavingsSummary(_ text: String) -> Bool {
        [
            "saving total",
            "savings total",
            "total saving",
            "total savings",
            "you saved",
            "you save",
            "total saved",
            "member savings",
            // Costco prints "INSTANT SAVINGS <total>" as a summary of the per-line
            // "X.XX-" instant savings, which are already counted individually.
            // Treat the summary as informational so it isn't double-counted.
            "instant savings"
        ].contains { text.contains($0) }
    }

    private static func unassignedInformationalSavingsCandidates(in receipt: ParsedReceipt) -> [UnassignedAmountCandidate] {
        receipt.unassignedAmountLines.enumerated().compactMap { index, line in
            guard containsInformationalSavingsSummary(line.lowercased()),
                  let amount = trailingAmountMinor(in: line),
                  amount != 0 else { return nil }
            return UnassignedAmountCandidate(index: index, amountMinor: abs(amount))
        }
    }

    private static func unassignedDiscountLineCandidates(in receipt: ParsedReceipt) -> [UnassignedAmountCandidate] {
        receipt.unassignedAmountLines.enumerated().compactMap { index, line in
            guard containsDiscountKeyword(line),
                  let amount = trailingAmountMinor(in: line),
                  amount != 0 else { return nil }
            return UnassignedAmountCandidate(index: index, amountMinor: abs(amount))
        }
    }

    private static func containsFeeKeyword(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        guard !containsFeeDiscountKeyword(lowercased) else { return false }

        let phrases = [
            "shipping & handling",
            "shipping and handling",
            "shipping/handling",
            "delivery fee",
            "delivery charge",
            "delivery service fee",
            "service fee",
            "service charge",
            "handling fee",
            "bag fee",
            "convenience fee",
            "processing fee",
            "small order fee",
            "ca redemp",
            "redemp va",
            "redemp val",
            "crv",
            "bottle deposit",
            "container deposit",
            "recycling fee",
            "运费",
            "配送费",
            "送货费",
            "服务费",
            "手续费",
            "包装费",
            "瓶罐押金",
            "回收费"
        ]

        if phrases.contains(where: { lowercased.contains($0) }) {
            return true
        }

        let trimmed = lowercased.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("shipping:") ||
            trimmed.hasPrefix("shipping ") ||
            trimmed.hasPrefix("delivery:") ||
            trimmed.hasPrefix("handling:")
    }

    private static func containsFeeDiscountKeyword(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        let phrases = [
            "free shipping",
            "free delivery",
            "shipping discount",
            "delivery discount",
            "shipping promo",
            "delivery promo",
            "shipping promotion",
            "delivery promotion",
            "shipping credit",
            "delivery credit",
            "waived shipping",
            "waived delivery",
            "运费优惠",
            "免运费",
            "免配送费",
            "配送费优惠"
        ]
        return phrases.contains { lowercased.contains($0) }
    }

    private static func unassignedFeeLineCandidates(in receipt: ParsedReceipt) -> [UnassignedAmountCandidate] {
        receipt.unassignedAmountLines.enumerated().compactMap { index, line in
            guard containsFeeKeyword(line),
                  let amount = trailingAmountMinor(in: line),
                  amount > 0 else { return nil }
            return UnassignedAmountCandidate(index: index, amountMinor: amount)
        }
    }

    private static func unassignedFeeDiscountLineCandidates(in receipt: ParsedReceipt) -> [UnassignedAmountCandidate] {
        receipt.unassignedAmountLines.enumerated().compactMap { index, line in
            guard containsFeeDiscountKeyword(line),
                  let amount = trailingAmountMinor(in: line),
                  amount != 0 else { return nil }
            return UnassignedAmountCandidate(index: index, amountMinor: abs(amount))
        }
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        let pattern = #"(^|[^a-z])"# + escaped + #"([^a-z]|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func trailingAmountMinor(in line: String) -> Int? {
        // Trailing "-" (e.g. Costco's "8.00-") marks a negative amount too.
        guard let regex = try? NSRegularExpression(
            pattern: #"\(?\s*[-+]?\s*[$¥￥]?\s*[-+]?\s*(\d{1,3}(?:,\d{3})*|\d+)(\.\d{1,2})?\s*-?\s*\)?$"#
        ) else {
            return nil
        }

        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let matchRange = Range(match.range, in: line),
              let wholeRange = Range(match.range(at: 1), in: line) else {
            return nil
        }

        let matchedText = String(line[matchRange])
        let isNegative = matchedText.contains("-") || {
            let trimmed = matchedText.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("(") && trimmed.hasSuffix(")")
        }()

        let wholeText = String(line[wholeRange]).replacingOccurrences(of: ",", with: "")
        guard let whole = Int(wholeText) else { return nil }

        var fraction = 0
        if match.range(at: 2).location != NSNotFound,
           let fractionRange = Range(match.range(at: 2), in: line) {
            let fractionText = String(line[fractionRange].dropFirst())
                .padding(toLength: 2, withPad: "0", startingAt: 0)
            guard let parsedFraction = Int(fractionText) else { return nil }
            fraction = parsedFraction
        }

        guard whole <= (Int.max - fraction) / 100 else { return nil }
        let amount = whole * 100 + fraction
        return isNegative ? -amount : amount
    }

    private struct AmountCandidate {
        let source: Source
        let amountMinor: Int
        let kind: Kind

        enum Source {
            case item(Int)
            case unassigned(Int)
        }

        enum Kind {
            case discount
            case fee
        }
    }

    private struct UnassignedAmountCandidate {
        let index: Int
        let amountMinor: Int
    }
}
