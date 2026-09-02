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

    /// 把「取自商品名规格数字的金额」清零，让它以缺失项的身份走到校对页标红，
    /// 而不是顶着一个非零的假价格混过去。
    ///
    /// 触发场景：淡墨小票把价格首位印虚，`JAPAN NOODLE 25.39 OZ  6.99` 这一行
    /// 的 6.99 整个没读到，模型退而把规格数字 25.39 当成了价格——一个凭空捏造
    /// 的"合理"数字，比留空危险得多。
    ///
    /// 三重保险，避免误伤正常小票：
    /// 1. **账已经平了就直接返回**——平账说明金额都对，无论长得多像规格数字；
    /// 2. 没印总额（`totalMinor <= 0`）时不动手，因为此时无从判断对错；
    /// 3. 规格数字必须是整行**最后一个**数字（见 `trailingSizeNumberMinor`），
    ///    "COKE 2 L 3.49" 这类真价格还在的行不受影响。
    public static func rejectingSizeNumberAmounts(_ receipt: ParsedReceipt) -> ParsedReceipt {
        guard receipt.totalMinor > 0, hasTotalMismatch(receipt) else { return receipt }

        var normalized = receipt
        var didReject = false
        for index in normalized.items.indices {
            let item = normalized.items[index]
            guard item.amountMinor != 0 else { continue }
            let searchText = item.sourceLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? item.name
                : item.sourceLine
            guard SuspectAmountDetector.trailingSizeNumberMinor(in: searchText) == item.amountMinor else { continue }
            normalized.items[index].amountMinor = 0
            didReject = true
        }
        return didReject ? normalized : receipt
    }

    private static func hasTotalMismatch(_ receipt: ParsedReceipt) -> Bool {
        ParsedReceiptValidator.validate(receipt).contains {
            if case .totalMismatch = $0 { return true }
            return false
        }
    }

    public static func applyReceiptLevelDiscountCandidates(_ receipt: ParsedReceipt, ocrTextLines: [String]) -> ParsedReceipt {
        // 规格数字冒充的价格先清掉：留着它会让下面这一串"凑总额"的启发式
        // 拿一个假数去配平，把错误摊到别的行上。
        //
        // CRV must be folded into its beverage BEFORE the fee-candidate search:
        // containsFeeKeyword matches deposit lines ("ca redemp"), so the search
        // would otherwise claim a dropped CRV as a fee to reconcile the total,
        // and mergingCRVIntoBeverages downstream would find nothing to merge.
        let receipt = foldingDroppedCRVLines(rejectingSizeNumberAmounts(receipt), ocrTextLines: ocrTextLines)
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
            // Second folding chance after the pipeline: discounts are normalized
            // by now, so a deposit that was unreachable up front (total not yet
            // reconciled) or recovered into the fee bucket can be attributed.
            return foldingDroppedCRVLines(
                applyReceiptLevelDiscountCandidates(receipt),
                ocrTextLines: ocrTextLines
            )
        }

        var augmented = receipt
        augmented.unassignedAmountLines.append(contentsOf: injectedCandidateLines)
        var normalized = applyReceiptLevelDiscountCandidates(augmented)
        let injectedLineSet = Set(injectedCandidateLines)
        normalized.unassignedAmountLines.removeAll { injectedLineSet.contains($0) }
        return foldingDroppedCRVLines(normalized, ocrTextLines: ocrTextLines)
    }

    /// Folds CRV / container-deposit lines into the beverage they belong to (the
    /// preceding item), tagging `crvMinor`, then attributes the printed sales tax
    /// to individual items via `ReceiptTaxAllocator`. Both are no-ops when there's
    /// nothing to attribute, so the receipt total is unaffected.
    ///
    /// When the model didn't return the tax rate / taxable base, they are
    /// recovered from the printed tax line in `ocrTextLines` (e.g.
    /// "4.49 SALES TAX10.50 0.47" → base 449, rate 1050bp) so attribution
    /// doesn't depend on model compliance.
    public static func applyingPerItemTaxAndCRV(_ receipt: ParsedReceipt, ocrTextLines: [String] = []) -> ParsedReceipt {
        var receipt = receipt
        if receipt.taxMinor > 0,
           receipt.taxRateBasisPoints == nil || receipt.taxableBaseMinor == nil,
           let printed = printedTaxRateAndBase(in: ocrTextLines, taxMinor: receipt.taxMinor) {
            receipt.taxRateBasisPoints = receipt.taxRateBasisPoints ?? printed.rateBasisPoints
            receipt.taxableBaseMinor = receipt.taxableBaseMinor ?? printed.baseMinor
        }
        return allocatingPerItemTax(mergingCRVIntoBeverages(receipt))
    }

    /// Parses the printed tax line for the rate and taxable base. Conservative by
    /// design: the line must mention "tax" and end with the known tax amount (the
    /// anchor); the rate token must carry a decimal point or "%" and sit before
    /// the amount (so a bare tax amount like "TAX 3.75" is never read as a rate).
    private static func printedTaxRateAndBase(in lines: [String], taxMinor: Int) -> (rateBasisPoints: Int?, baseMinor: Int?)? {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:,\d{3})*|\d+)(\.\d{1,2})?(%?)"#) else { return nil }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.lowercased().contains("tax") else { continue }

            let matches = regex.matches(in: line, range: NSRange(line.startIndex..., in: line))
            let tokens: [(valueMinor: Int, hasDecimal: Bool, hasPercent: Bool)] = matches.compactMap { match in
                guard let wholeRange = Range(match.range(at: 1), in: line),
                      let whole = Int(line[wholeRange].replacingOccurrences(of: ",", with: "")) else { return nil }
                var fraction = 0
                var hasDecimal = false
                if match.range(at: 2).location != NSNotFound, let fractionRange = Range(match.range(at: 2), in: line) {
                    hasDecimal = true
                    let digits = line[fractionRange].dropFirst()   // strip "."
                    fraction = (Int(digits) ?? 0) * (digits.count == 1 ? 10 : 1)
                }
                let hasPercent = match.range(at: 3).length > 0
                return (whole * 100 + fraction, hasDecimal, hasPercent)
            }

            // Anchor: the trailing amount is the tax we already know about.
            guard tokens.count >= 2, let last = tokens.last, last.valueMinor == taxMinor else { continue }

            let rateToken = tokens[tokens.count - 2]
            let rateBasisPoints: Int?
            if rateToken.hasDecimal || rateToken.hasPercent,
               (100...2500).contains(rateToken.valueMinor) {   // 1%...25%, in basis points
                rateBasisPoints = rateToken.valueMinor
            } else {
                rateBasisPoints = nil
            }

            let baseToken = tokens.count >= 3 ? tokens[0] : nil
            let baseMinor: Int?
            if let baseToken, baseToken.hasDecimal, !baseToken.hasPercent, baseToken.valueMinor > taxMinor {
                baseMinor = baseToken.valueMinor
            } else {
                baseMinor = nil
            }

            if rateBasisPoints != nil || baseMinor != nil {
                return (rateBasisPoints, baseMinor)
            }
        }
        return nil
    }

    /// Recovers CRV / container-deposit lines that the model did not return as
    /// items: folds each printed CRV row into the nearest preceding item row.
    ///
    /// The evidence is local to the printed rows: an unambiguous amount on a
    /// CRV/deposit row and an exact source-row match above it. Receipt-level
    /// reconciliation is deliberately not a gate here; unrelated OCR/model
    /// errors must not make a visible deposit disappear. Any remaining total
    /// mismatch stays visible for review.
    private static func foldingDroppedCRVLines(_ receipt: ParsedReceipt, ocrTextLines: [String]) -> ParsedReceipt {
        guard !receipt.items.isEmpty,
              // Already an item — mergingCRVIntoBeverages will take it from here.
              !receipt.items.contains(where: { isCRVLine("\($0.name) \($0.sourceLine)") })
        else { return receipt }

        var normalized = receipt
        var recoveredSum = 0
        for (rowIndex, rawLine) in ocrTextLines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isCRVLine(line),
                  let amount = unambiguousCRVAmountMinor(in: line),
                  amount > 0,
                  let targetIndex = nearestItemIndex(above: rowIndex, rows: ocrTextLines, items: normalized.items),
                  // A prior pass or the parser had already attributed this item
                  // at function entry. Multiple evidenced rows for one item may
                  // still accumulate during this pass.
                  receipt.items[targetIndex].crvMinor == 0
            else { continue }

            normalized.items[targetIndex].amountMinor += amount
            normalized.items[targetIndex].crvMinor += amount
            recoveredSum += amount
            normalized.unassignedAmountLines.removeAll {
                $0.trimmingCharacters(in: .whitespacesAndNewlines) == line
            }
        }

        // Preserve the existing "CRV misfiled as tip" recovery without using
        // the receipt total as a judge. An unprinted tip bucket that exactly
        // mirrors the locally evidenced rows is the duplicate representation;
        // an actual printed tip/service-charge row always wins and stays put.
        if recoveredSum > 0,
           normalized.tipMinor == recoveredSum,
           !PhantomTipRejector.mentionsTip(in: ocrTextLines) {
            normalized.tipMinor = 0
        }
        return normalized
    }

    /// Returns a CRV amount only when the row itself has a single defensible
    /// interpretation. Amounts printed after the CRV/deposit keyword take
    /// precedence over unit-rate text before it ("$0.05 CRV $0.20 F"). If the
    /// relevant side contains conflicting values, leave the row for review.
    private static func unambiguousCRVAmountMinor(in line: String) -> Int? {
        guard let keywordRange = firstCRVKeywordRange(in: line) else { return nil }
        let amounts = decimalAmounts(in: line)
        if amounts.isEmpty {
            return trailingAmountMinor(in: line)
        }

        let amountsAfterKeyword = amounts.filter { $0.range.location >= NSMaxRange(keywordRange) }
        let candidates = amountsAfterKeyword.isEmpty ? amounts : amountsAfterKeyword
        let uniqueAmounts = Set(candidates.map(\.amountMinor))
        guard uniqueAmounts.count == 1 else { return nil }
        return uniqueAmounts.first
    }

    private static func decimalAmounts(in line: String) -> [(amountMinor: Int, range: NSRange)] {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:,\d{3})*|\d+)\.(\d{2})"#) else { return [] }
        let range = NSRange(line.startIndex..., in: line)
        return regex.matches(in: line, range: range).compactMap { match in
            guard let wholeRange = Range(match.range(at: 1), in: line),
                  let fractionRange = Range(match.range(at: 2), in: line),
                  let whole = Int(line[wholeRange].replacingOccurrences(of: ",", with: "")),
                  let fraction = Int(line[fractionRange]) else { return nil }
            return (whole * 100 + fraction, match.range)
        }
    }

    /// The item whose source row sits closest above `rowIndex` — receipts print
    /// the deposit directly under the beverage it belongs to.
    private static func nearestItemIndex(above rowIndex: Int, rows: [String], items: [ParsedReceiptItem]) -> Int? {
        var row = rowIndex - 1
        while row >= 0 {
            let text = rows[row].trimmingCharacters(in: .whitespacesAndNewlines)
            if !isCRVLine(text) {
                let matches = items.indices.filter {
                    items[$0].sourceLine.trimmingCharacters(in: .whitespacesAndNewlines) == text
                }
                if !matches.isEmpty {
                    // Same product bought twice prints identical rows; pair the
                    // Nth occurrence of the row with the Nth item bearing it.
                    let occurrence = (0...row).count {
                        rows[$0].trimmingCharacters(in: .whitespacesAndNewlines) == text
                    }
                    return matches[min(occurrence, matches.count) - 1]
                }
            }
            row -= 1
        }
        return nil
    }

    private static func mergingCRVIntoBeverages(_ receipt: ParsedReceipt) -> ParsedReceipt {
        var items = receipt.items
        var index = items.count - 1
        while index >= 0 {
            let item = items[index]
            if index > 0, isCRVLine("\(item.name) \(item.sourceLine)") {
                items[index - 1].amountMinor += item.amountMinor
                items[index - 1].crvMinor += item.amountMinor
                items.remove(at: index)
            }
            index -= 1
        }
        var normalized = receipt
        normalized.items = items
        return normalized
    }

    private static func allocatingPerItemTax(_ receipt: ParsedReceipt) -> ParsedReceipt {
        guard receipt.taxMinor > 0, !receipt.items.isEmpty else { return receipt }
        let allocation = ReceiptTaxAllocator.allocate(
            itemAmountsMinor: receipt.items.map(\.amountMinor),
            taxableFlags: receipt.items.map(\.isTaxable),
            printedTaxMinor: receipt.taxMinor,
            taxRateBasisPoints: receipt.taxRateBasisPoints,
            printedTaxableBaseMinor: receipt.taxableBaseMinor
        )
        // Couldn't reconcile against the printed tax — keep it lumped (and split
        // proportionally downstream) rather than guess.
        guard allocation.confidence != .unattributed else { return receipt }

        // Like CRV: the attributed tax is folded into the item's price (the item
        // shows what it actually costs; taxMinor is the tag explaining how much
        // of that is tax) and leaves the receipt-level tax bucket. The apportion
        // sums exactly to the printed tax, so the bucket empties completely and
        // items + tax + tip - discount == total still holds.
        var normalized = receipt
        for index in normalized.items.indices {
            let taxMinor = allocation.perItemTaxMinor[index]
            normalized.items[index].taxMinor = taxMinor
            normalized.items[index].isTaxable = taxMinor > 0
            normalized.items[index].amountMinor += taxMinor
        }
        normalized.taxMinor = 0
        return normalized
    }

    private static let crvKeywords = [
        "crv", "ca redemp", "redemp va", "redemp val", "bottle deposit", "container deposit", "瓶罐押金", "容器押金"
    ]

    private static func isCRVLine(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return crvKeywords.contains { lowercased.contains($0) }
    }

    private static func firstCRVKeywordRange(in text: String) -> NSRange? {
        let lowercased = text.lowercased()
        let fullRange = NSRange(lowercased.startIndex..., in: lowercased)
        return crvKeywords
            .compactMap { keyword -> NSRange? in
                let range = (lowercased as NSString).range(of: keyword, options: [], range: fullRange)
                return range.location == NSNotFound ? nil : range
            }
            .min { lhs, rhs in lhs.location < rhs.location }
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
            // CRV/container deposits stay as items so they can be folded into the
            // beverage they belong to (see mergingCRVIntoBeverages); don't divert
            // them into the tip/fee bucket.
            guard containsFeeKeyword(text),
                  !isCRVLine(text),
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
