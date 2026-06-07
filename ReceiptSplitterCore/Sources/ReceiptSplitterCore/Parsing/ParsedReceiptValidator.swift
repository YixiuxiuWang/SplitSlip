public enum ParsedReceiptValidationIssue: Equatable, Sendable {
    case emptyItems
    case totalMismatch(expectedMinor: Int, actualMinor: Int)
    case negativeAmount(field: String)
}

public enum ParsedReceiptValidator {
    public static func validate(_ receipt: ParsedReceipt) -> [ParsedReceiptValidationIssue] {
        var issues: [ParsedReceiptValidationIssue] = []
        if receipt.items.isEmpty { issues.append(.emptyItems) }
        if receipt.taxMinor < 0 { issues.append(.negativeAmount(field: "taxMinor")) }
        if receipt.tipMinor < 0 { issues.append(.negativeAmount(field: "tipMinor")) }
        if receipt.discountMinor < 0 { issues.append(.negativeAmount(field: "discountMinor")) }
        let itemTotal = receipt.items.reduce(0) { $0 + $1.amountMinor }
        let expected = itemTotal + receipt.taxMinor + receipt.tipMinor - receipt.discountMinor
        if expected != receipt.totalMinor {
            issues.append(.totalMismatch(expectedMinor: expected, actualMinor: receipt.totalMinor))
        }
        return issues
    }
}
