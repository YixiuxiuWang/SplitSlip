import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class SettlementViewModel {
    let currency: Currency
    let maxAmountMinor: Int
    var amountText: String

    init(currency: Currency, maxAmountMinor: Int) {
        self.currency = currency
        let normalizedMaxAmountMinor = Self.absoluteMinorUnits(maxAmountMinor)
        self.maxAmountMinor = normalizedMaxAmountMinor
        self.amountText = Money(minorUnits: normalizedMaxAmountMinor, currency: currency)
            .displayString
            .replacingOccurrences(of: currency.symbol, with: "")
    }

    var amountMinor: Int {
        Self.parseMinorUnits(from: amountText) ?? 0
    }

    var canSave: Bool {
        amountMinor > 0 && amountMinor <= maxAmountMinor
    }

    private static func parseMinorUnits(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        guard let majorPart = parts.first, !majorPart.isEmpty, majorPart.allSatisfy(\.isNumber) else { return nil }

        let fractionPart = parts.count == 2 ? parts[1] : ""
        guard fractionPart.count <= 2, fractionPart.allSatisfy(\.isNumber) else { return nil }

        let paddedFraction = fractionPart.padding(toLength: 2, withPad: "0", startingAt: 0)
        guard let major = Int(majorPart), let minor = Int(paddedFraction) else { return nil }
        let majorMinorUnits = major.multipliedReportingOverflow(by: 100)
        guard !majorMinorUnits.overflow else { return nil }
        let total = majorMinorUnits.partialValue.addingReportingOverflow(minor)
        guard !total.overflow else { return nil }
        return total.partialValue
    }

    static func absoluteMinorUnits(_ amountMinor: Int) -> Int {
        amountMinor == Int.min ? Int.max : abs(amountMinor)
    }
}
