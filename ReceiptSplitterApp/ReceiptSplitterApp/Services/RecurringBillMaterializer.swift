import Foundation
import ReceiptSplitterCore

/// Turns a recurring-bill occurrence into the same Receipt graph that manual
/// entry already builds: ParsedReceipt → SplitMatrixViewModel → Receipt +
/// ReceiptItem + ItemShare.
enum RecurringBillMaterializer {
    static func makeParsedReceipt(
        bill: RecurringBill,
        occurrence: Date,
        amountMinor: Int,
        calendar: Calendar = .current
    ) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: bill.displayName,
            dateISO8601: isoDateString(from: occurrence, calendar: calendar),
            currency: bill.currency,
            items: [
                ParsedReceiptItem(
                    name: bill.displayName,
                    quantity: 1,
                    amountMinor: amountMinor,
                    sourceLine: bill.displayName
                )
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: amountMinor,
            unassignedAmountLines: [],
            category: bill.category
        )
    }

    static func materialize(
        bill: RecurringBill,
        occurrence: Date,
        amountMinor: Int,
        selfPerson: Person,
        people: [Person],
        calendar: Calendar = .current
    ) -> (receipt: Receipt, items: [ReceiptItem], shares: [ItemShare]) {
        let parsed = makeParsedReceipt(
            bill: bill,
            occurrence: occurrence,
            amountMinor: amountMinor,
            calendar: calendar
        )
        let everyone = [selfPerson] + people.filter { $0.id != selfPerson.id }
        let payer = everyone.first { $0.id == bill.payerPersonId } ?? selfPerson
        let split = SplitMatrixViewModel(
            parsedReceipt: parsed,
            payer: payer,
            people: everyone,
            source: .recurring,
            defaultParticipants: [selfPerson]
        )
        var receipt = split.receipt!
        // SplitMatrix parses yyyy-MM-dd as UTC midnight. The scheduler's
        // occurrence is local noon; keep that date so the ledger day matches.
        receipt.date = occurrence
        return (receipt, split.items, split.shares)
    }

    static func parseAmountMinor(from text: String) -> Int? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")

        guard !normalized.isEmpty, !normalized.hasPrefix("-") else { return nil }
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }

        let wholePart = String(parts[0])
        let fractionPart = parts.count == 2 ? String(parts[1]) : ""
        guard wholePart.isEmpty || wholePart.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else { return nil }
        guard fractionPart.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else { return nil }
        guard fractionPart.count <= 2 else { return nil }

        let whole = wholePart.isEmpty ? 0 : Int(wholePart)
        guard let whole else { return nil }
        let paddedFraction = fractionPart.padding(toLength: 2, withPad: "0", startingAt: 0)
        let cents = paddedFraction.isEmpty ? 0 : Int(paddedFraction)
        guard let cents else { return nil }
        guard whole <= (Int.max - cents) / 100 else { return nil }
        return whole * 100 + cents
    }

    static func amountText(minorUnits: Int) -> String {
        let major = minorUnits / 100
        let cents = abs(minorUnits % 100)
        if cents == 0 {
            return "\(major)"
        }
        return String(format: "%d.%02d", major, cents)
    }

    private static func isoDateString(from date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
