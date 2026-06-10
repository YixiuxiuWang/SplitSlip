import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class ReceiptReviewViewModel {
    var parsedReceipt: ParsedReceipt

    init(parsedReceipt: ParsedReceipt) {
        self.parsedReceipt = parsedReceipt
    }

    init(receipt: Receipt, items: [ReceiptItem]) {
        self.parsedReceipt = ParsedReceipt(
            merchantName: receipt.merchantName,
            dateISO8601: Self.isoDateFormatter.string(from: receipt.date),
            currency: receipt.currency,
            items: items.map { item in
                ParsedReceiptItem(
                    name: item.name,
                    quantity: item.quantity,
                    amountMinor: item.amountMinor,
                    sourceLine: item.sourceLineReference ?? item.name
                )
            },
            taxMinor: receipt.taxMinor,
            tipMinor: receipt.tipMinor,
            discountMinor: receipt.discountMinor,
            totalMinor: receipt.rawTotalMinor,
            unassignedAmountLines: []
        )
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

    func amountText(for minorUnits: Int) -> String {
        let absoluteMinorUnits = abs(minorUnits)
        let major = absoluteMinorUnits / 100
        let minor = absoluteMinorUnits % 100
        let sign = minorUnits < 0 ? "-" : ""
        return "\(sign)\(major).\(minor < 10 ? "0\(minor)" : "\(minor)")"
    }

    func updateItemName(at index: Int, text: String) {
        guard parsedReceipt.items.indices.contains(index) else { return }
        parsedReceipt.items[index].name = text
    }

    func updateItemAmount(at index: Int, text: String) {
        guard parsedReceipt.items.indices.contains(index), let amountMinor = Self.parseMinorUnits(from: text) else { return }
        parsedReceipt.items[index].amountMinor = amountMinor
    }

    func updateTaxAmount(text: String) {
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return }
        parsedReceipt.taxMinor = amountMinor
    }

    func updateTipAmount(text: String) {
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return }
        parsedReceipt.tipMinor = amountMinor
    }

    func updateDiscountAmount(text: String) {
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return }
        parsedReceipt.discountMinor = amountMinor
    }

    func updateTotalAmount(text: String) {
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return }
        parsedReceipt.totalMinor = amountMinor
    }

    func addItem() {
        parsedReceipt.items.append(
            ParsedReceiptItem(
                name: "新项目",
                quantity: 1,
                amountMinor: 0,
                sourceLine: "manual review item"
            )
        )
    }

    func removeItem(at index: Int) {
        guard parsedReceipt.items.indices.contains(index) else { return }
        parsedReceipt.items.remove(at: index)
    }

    func convertUnassignedLineToItem(at index: Int) {
        guard parsedReceipt.unassignedAmountLines.indices.contains(index) else { return }
        let line = parsedReceipt.unassignedAmountLines.remove(at: index)
        let extracted = Self.extractAmount(fromLine: line)
        parsedReceipt.items.append(
            ParsedReceiptItem(
                name: extracted.name.isEmpty ? line : extracted.name,
                quantity: 1,
                amountMinor: extracted.amountMinor ?? 0,
                sourceLine: line
            )
        )
    }

    func ignoreUnassignedLine(at index: Int) {
        guard parsedReceipt.unassignedAmountLines.indices.contains(index) else { return }
        parsedReceipt.unassignedAmountLines.remove(at: index)
    }

    /// Pulls the trailing monetary value out of an OCR line so the converted
    /// item starts with a sensible amount instead of always zero.
    static func extractAmount(fromLine line: String) -> (name: String, amountMinor: Int?) {
        guard let regex = try? NSRegularExpression(pattern: #"[-]?[$¥￥]?\s*(\d{1,3}(?:,\d{3})*|\d+)(\.\d{1,2})?\s*$"#) else {
            return (line.trimmingCharacters(in: .whitespaces), nil)
        }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let matchRange = Range(match.range, in: line) else {
            return (line.trimmingCharacters(in: .whitespaces), nil)
        }

        let amountText = String(line[matchRange])
        let name = String(line[..<matchRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let amountMinor = parseMinorUnits(from: amountText).flatMap { $0 >= 0 ? $0 : nil }
        return (name, amountMinor)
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

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func parseMinorUnits(from text: String) -> Int? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")

        guard !normalized.isEmpty else { return nil }
        let isNegative = normalized.hasPrefix("-")
        let numberText = isNegative ? String(normalized.dropFirst()) : normalized
        guard !numberText.isEmpty else { return nil }

        let parts = numberText.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let wholePart = String(parts[0])
        let fractionPart = parts.count == 2 ? String(parts[1]) : ""
        guard wholePart.isEmpty || wholePart.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else { return nil }
        guard fractionPart.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else { return nil }
        guard fractionPart.count <= 2 else { return nil }

        let whole = wholePart.isEmpty ? 0 : Int(wholePart)
        guard let whole else { return nil }
        let paddedFraction = fractionPart.padding(toLength: 2, withPad: "0", startingAt: 0)
        let minor = paddedFraction.isEmpty ? 0 : Int(paddedFraction)
        guard let minor else { return nil }
        guard whole <= (Int.max - minor) / 100 else { return nil }

        let result = whole * 100 + minor
        return isNegative ? -result : result
    }
}
