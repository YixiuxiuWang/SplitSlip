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
            return "金额不能为负数：\(displayLabel(forNegativeAmountField: field))"
        case let .nonPositiveQuantity(itemName):
            return "项目数量需要大于 0：\(itemName)"
        }
    }

    private func displayLabel(forNegativeAmountField field: String) -> String {
        switch field {
        case "totalMinor":
            return "总额"
        case "taxMinor":
            return "税费"
        case "tipMinor":
            return "小费"
        case "discountMinor":
            return "折扣"
        default:
            return itemName(forNegativeAmountField: field) ?? field
        }
    }

    private func itemName(forNegativeAmountField field: String) -> String? {
        guard field.hasPrefix("items[") else { return nil }
        guard let closingBracket = field.firstIndex(of: "]") else { return nil }

        let indexStart = field.index(field.startIndex, offsetBy: "items[".count)
        let indexText = field[indexStart..<closingBracket]
        guard let index = Int(indexText), parsedReceipt.items.indices.contains(index) else { return nil }
        return parsedReceipt.items[index].name
    }
}
