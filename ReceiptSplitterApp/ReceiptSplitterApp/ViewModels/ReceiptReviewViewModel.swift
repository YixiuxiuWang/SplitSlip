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
        for issue in issues {
            if case let .totalMismatch(expectedMinor, actualMinor) = issue {
                let diff = abs(actualMinor - expectedMinor)
                return "总额差 \(Money(minorUnits: diff, currency: parsedReceipt.currency).displayString)"
            }
        }
        return nil
    }
}
