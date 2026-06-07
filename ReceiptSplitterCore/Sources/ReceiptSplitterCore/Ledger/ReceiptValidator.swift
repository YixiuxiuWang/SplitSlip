public enum ReceiptTotalValidationResult: Equatable {
    case valid
    case mismatch(expectedMinor: Int, actualMinor: Int, differenceMinor: Int)
}

public enum ReceiptValidator {
    public static func validateTotal(itemTotalMinor: Int, taxMinor: Int, tipMinor: Int, discountMinor: Int, rawTotalMinor: Int) -> ReceiptTotalValidationResult {
        let expected = itemTotalMinor + taxMinor + tipMinor - discountMinor
        if expected == rawTotalMinor { return .valid }
        return .mismatch(expectedMinor: expected, actualMinor: rawTotalMinor, differenceMinor: rawTotalMinor - expected)
    }
}
