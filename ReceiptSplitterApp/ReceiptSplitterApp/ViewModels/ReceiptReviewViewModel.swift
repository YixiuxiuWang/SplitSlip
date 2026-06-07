import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class ReceiptReviewViewModel {
    var parsedReceipt: ParsedReceipt

    init(parsedReceipt: ParsedReceipt) {
        self.parsedReceipt = parsedReceipt
    }

    var validationMessage: String? {
        let issues = ParsedReceiptValidator.validate(parsedReceipt)
        if case let .totalMismatch(expectedMinor, actualMinor) = issues.first {
            let diff = abs(actualMinor - expectedMinor)
            return "总额差 \(Money(minorUnits: diff, currency: parsedReceipt.currency).displayString)"
        }
        return nil
    }
}
