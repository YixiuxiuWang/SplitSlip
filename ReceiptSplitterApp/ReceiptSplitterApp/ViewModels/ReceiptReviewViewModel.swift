import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class ReceiptReviewViewModel {
    var parsedReceipt: ParsedReceipt

    init(parsedReceipt: ParsedReceipt) {
        self.parsedReceipt = parsedReceipt
    }

    var validationIssues: [ParsedReceiptValidationIssue] {
        ParsedReceiptValidator.validate(parsedReceipt)
    }

    var isValid: Bool {
        validationIssues.isEmpty
    }

    var validationMessage: String? {
        for issue in validationIssues {
            if case let .totalMismatch(expectedMinor, actualMinor) = issue {
                let diff = abs(actualMinor - expectedMinor)
                return "总额差 \(Money(minorUnits: diff, currency: parsedReceipt.currency).displayString)"
            }
        }
        return validationIssues.compactMap(message(for:)).first
    }

    private func message(for issue: ParsedReceiptValidationIssue) -> String? {
        switch issue {
        case .emptyItems:
            return nil
        case .totalMismatch:
            return nil
        case let .negativeAmount(field):
            return "金额不能为负数：\(field)"
        case let .nonPositiveQuantity(itemName):
            return "项目数量需要大于 0：\(itemName)"
        }
    }
}
