public enum ParsedReceiptValidationIssue: Equatable, Sendable {
    case emptyItems
    case totalMismatch(expectedMinor: Int, actualMinor: Int)
    case negativeAmount(field: String)
    case nonPositiveQuantity(itemName: String)
}

public enum ParsedReceiptValidator {
    /// Receipts whose items + tax + tip - discount land within this many minor
    /// units of the printed total are treated as balanced. A long receipt can be
    /// off by a few cents from per-line tax rounding or a single-digit OCR slip;
    /// flagging that as an error just nags the user over noise that doesn't matter
    /// once the bill is split. The normalizer still attempts an exact reconcile
    /// first; this only forgives the residual it cannot recover.
    public static let totalToleranceMinor = 10

    public static func validate(_ receipt: ParsedReceipt) -> [ParsedReceiptValidationIssue] {
        var issues: [ParsedReceiptValidationIssue] = []
        if receipt.items.isEmpty { issues.append(.emptyItems) }
        if receipt.totalMinor < 0 { issues.append(.negativeAmount(field: "totalMinor")) }
        if receipt.taxMinor < 0 { issues.append(.negativeAmount(field: "taxMinor")) }
        if receipt.tipMinor < 0 { issues.append(.negativeAmount(field: "tipMinor")) }
        if receipt.discountMinor < 0 { issues.append(.negativeAmount(field: "discountMinor")) }
        if receipt.customTipMinor < 0 { issues.append(.negativeAmount(field: "customTipMinor")) }
        for (index, item) in receipt.items.enumerated() {
            if item.amountMinor < 0 {
                issues.append(.negativeAmount(field: "items[\(index)].amountMinor"))
            }
            if item.quantity <= 0 {
                issues.append(.nonPositiveQuantity(itemName: item.name))
            }
        }
        let itemTotal = receipt.items.reduce(0) { $0 + $1.amountMinor }
        let expected = itemTotal + receipt.taxMinor + receipt.tipMinor - receipt.discountMinor
        if abs(expected - receipt.totalMinor) > totalToleranceMinor {
            issues.append(.totalMismatch(expectedMinor: expected, actualMinor: receipt.totalMinor))
        }
        return issues
    }
}
