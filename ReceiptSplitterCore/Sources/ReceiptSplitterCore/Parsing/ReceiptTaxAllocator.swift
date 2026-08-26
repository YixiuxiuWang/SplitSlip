import Foundation

/// Attributes a receipt's printed sales tax to individual items.
///
/// Accuracy-first hybrid: the per-item tax flags from OCR are only a *prior*. The
/// result is trusted when the taxable set reconciles with the receipt's own
/// printed taxable base / rate. If the flags disagree with the printed base we
/// correct them with the minimal change that makes a subset sum to that base
/// (subset-sum, pruned by the flags). If nothing reconciles we don't guess —
/// `confidence == .unattributed` and the caller keeps the tax lumped.
public enum ReceiptTaxAllocator {
    public enum Confidence: String, Codable, Equatable, Sendable {
        /// Taxable set matches the printed base/rate (directly or after correction).
        case reconciled
        /// No printed base or rate to verify against; trusted the flags as-is.
        case flagsOnly
        /// Could not reconcile against the printed tax; keep it lumped.
        case unattributed
    }

    public struct Allocation: Equatable, Sendable {
        public let perItemTaxMinor: [Int]
        public let confidence: Confidence
        public init(perItemTaxMinor: [Int], confidence: Confidence) {
            self.perItemTaxMinor = perItemTaxMinor
            self.confidence = confidence
        }
    }

    public static func allocate(
        itemAmountsMinor: [Int],
        taxableFlags: [Bool],
        printedTaxMinor: Int,
        taxRateBasisPoints: Int? = nil,
        printedTaxableBaseMinor: Int? = nil,
        toleranceMinor: Int = 2
    ) -> Allocation {
        let n = itemAmountsMinor.count
        let zero = Array(repeating: 0, count: n)
        guard taxableFlags.count == n else {
            return Allocation(perItemTaxMinor: zero, confidence: .unattributed)
        }
        // No tax → every item is tax-free, trivially consistent.
        if printedTaxMinor <= 0 {
            return Allocation(perItemTaxMinor: zero, confidence: .reconciled)
        }

        var taxable = taxableFlags
        let candidateBase = maskedSum(itemAmountsMinor, taxable)
        let confidence: Confidence

        if reconciles(base: candidateBase, tax: printedTaxMinor, rateBips: taxRateBasisPoints, printedBase: printedTaxableBaseMinor, tolerance: toleranceMinor) {
            confidence = .reconciled
        } else if let window = correctionWindow(tax: printedTaxMinor, rateBips: taxRateBasisPoints, printedBase: printedTaxableBaseMinor, tolerance: toleranceMinor) {
            guard let corrected = minFlipSubset(amounts: itemAmountsMinor, targetWindow: window.range, center: window.center, flags: taxableFlags) else {
                return Allocation(perItemTaxMinor: zero, confidence: .unattributed)
            }
            taxable = corrected
            confidence = .reconciled
        } else {
            confidence = .flagsOnly   // nothing to verify against; trust the flags
        }

        let taxableBase = maskedSum(itemAmountsMinor, taxable)
        guard taxableBase > 0 else {
            return Allocation(perItemTaxMinor: zero, confidence: .unattributed)
        }
        let perItem = apportion(total: printedTaxMinor, weights: itemAmountsMinor, mask: taxable, base: taxableBase)
        return Allocation(perItemTaxMinor: perItem, confidence: confidence)
    }

    // MARK: - Helpers

    private static func maskedSum(_ amounts: [Int], _ mask: [Bool]) -> Int {
        zip(amounts, mask).reduce(0) { $1.1 ? $0 + $1.0 : $0 }
    }

    private static func reconciles(base: Int, tax: Int, rateBips: Int?, printedBase: Int?, tolerance: Int) -> Bool {
        if let printedBase { return abs(base - printedBase) <= tolerance }
        if let rateBips, rateBips > 0 {
            let expected = Int((Double(base) * Double(rateBips) / 10000.0).rounded())
            return abs(expected - tax) <= tolerance
        }
        return false
    }

    /// Range of taxable bases the corrected subset may sum to. A printed base is
    /// authoritative up to `tolerance`; a rate alone defines the whole interval of
    /// bases whose tax rounds to the printed amount — pinning a single rounded
    /// value would miss the true base by an off-by-one (e.g. 47¢ at 10.5% allows
    /// any base in 443...452, not just 448).
    private static func correctionWindow(tax: Int, rateBips: Int?, printedBase: Int?, tolerance: Int) -> (range: ClosedRange<Int>, center: Int)? {
        if let printedBase {
            return (max(0, printedBase - tolerance)...(printedBase + tolerance), printedBase)
        }
        if let rateBips, rateBips > 0 {
            // base*rate/10000 rounds (half away from zero) to tax±tolerance.
            let lower = (tax - tolerance) * 10000 - 5000
            let upper = (tax + tolerance) * 10000 + 5000 - 1
            let lo = max(0, (lower + rateBips - 1) / rateBips)   // ceil
            let hi = upper / rateBips                            // floor
            let center = Int((Double(tax) * 10000.0 / Double(rateBips)).rounded())
            return lo <= hi ? (lo...hi, center) : nil
        }
        return nil
    }

    /// Subset of items summing to a value inside `targetWindow`, minimizing flag
    /// flips; ties go to the base closest to `center` (the printed/derived base —
    /// the most likely truth). Knapsack over positive amounts (zero-amount items
    /// keep their flag and don't affect the base). Returns nil if no sum in the
    /// window is reachable or the window is too large.
    private static func minFlipSubset(amounts: [Int], targetWindow: ClosedRange<Int>, center: Int, flags: [Bool]) -> [Bool]? {
        let bound = targetWindow.upperBound
        guard bound >= 0, bound <= 200_000 else { return nil }   // bound DP size ($2000)
        let positive = amounts.indices.filter { amounts[$0] > 0 }
        let m = positive.count
        let unreachable = Int.max
        // dp[k][s] = min Σ(delta) over the first k positive items summing to s.
        // delta_i = -1 if flagged (want it in), +1 if not flagged (want it out).
        var dp = Array(repeating: Array(repeating: unreachable, count: bound + 1), count: m + 1)
        dp[0][0] = 0
        for k in 1...max(m, 1) where m > 0 {
            let i = positive[k - 1]
            let amount = amounts[i]
            let delta = flags[i] ? -1 : 1
            for s in 0...bound {
                var best = dp[k - 1][s]                      // exclude item i
                if s >= amount, dp[k - 1][s - amount] != unreachable {
                    best = min(best, dp[k - 1][s - amount] + delta)   // include item i
                }
                dp[k][s] = best
            }
        }

        // Best reachable base inside the window: fewest flips, then nearest the
        // printed/derived base.
        var target: Int?
        var bestFlips = unreachable
        for s in targetWindow where dp[m][s] != unreachable {
            let isBetter: Bool
            if dp[m][s] != bestFlips {
                isBetter = dp[m][s] < bestFlips
            } else if let current = target {
                isBetter = abs(s - center) < abs(current - center)
            } else {
                isBetter = true
            }
            if isBetter {
                bestFlips = dp[m][s]
                target = s
            }
        }
        guard var s = target else { return nil }

        var result = flags
        for i in positive { result[i] = false }   // clear positive items; set chosen ones
        var k = m
        while k >= 1 {
            let i = positive[k - 1]
            let amount = amounts[i]
            let delta = flags[i] ? -1 : 1
            if s >= amount, dp[k - 1][s - amount] != unreachable, dp[k - 1][s - amount] + delta == dp[k][s] {
                result[i] = true
                s -= amount
            }
            k -= 1
        }
        return result
    }

    /// Apportion `total` across masked items proportionally to their amount, using
    /// largest-remainder so the per-item taxes sum to `total` exactly.
    private static func apportion(total: Int, weights: [Int], mask: [Bool], base: Int) -> [Int] {
        var result = Array(repeating: 0, count: weights.count)
        var fractional: [(index: Int, frac: Double)] = []
        var allocated = 0
        for i in weights.indices where mask[i] && weights[i] > 0 {
            let exact = Double(total) * Double(weights[i]) / Double(base)
            let floored = Int(exact.rounded(.down))
            result[i] = floored
            allocated += floored
            fractional.append((i, exact - Double(floored)))
        }
        var remainder = total - allocated
        fractional.sort { $0.frac > $1.frac }
        var k = 0
        while remainder > 0, !fractional.isEmpty {
            result[fractional[k % fractional.count].index] += 1
            remainder -= 1
            k += 1
        }
        return result
    }
}
