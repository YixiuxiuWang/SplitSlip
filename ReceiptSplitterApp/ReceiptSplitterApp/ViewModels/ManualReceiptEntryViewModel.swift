import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class ManualReceiptEntryViewModel {
    var merchantName = ""
    var currency: Currency
    var totalText = ""
    var itemName = ""
    var itemAmountText = ""
    private(set) var items: [ParsedReceiptItem] = []
    var errorMessage: String?

    init(currency: Currency = UserDefaultsAppSettingsStore().loadDefaultCurrency()) {
        self.currency = currency
    }

    func addItem() -> Bool {
        let trimmedName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "请输入项目名"
            return false
        }
        guard let amountMinor = Self.parseMinorUnits(from: itemAmountText), amountMinor > 0 else {
            errorMessage = "请输入有效金额"
            return false
        }

        items.append(
            ParsedReceiptItem(
                name: trimmedName,
                quantity: 1,
                amountMinor: amountMinor,
                sourceLine: "\(trimmedName) \(Money(minorUnits: amountMinor, currency: currency).displayString)"
            )
        )
        itemName = ""
        itemAmountText = ""
        errorMessage = nil
        return true
    }

    func makeParsedReceipt(date: Date = .now, timeZone: TimeZone = .autoupdatingCurrent) -> ParsedReceipt? {
        guard let totalMinor = Self.parseMinorUnits(from: totalText), totalMinor > 0 else {
            errorMessage = "请输入有效总额"
            return nil
        }
        guard !items.isEmpty else {
            errorMessage = "请至少添加一个项目"
            return nil
        }

        let trimmedMerchant = merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
        errorMessage = nil
        return ParsedReceipt(
            merchantName: trimmedMerchant.isEmpty ? "未命名商家" : trimmedMerchant,
            dateISO8601: Self.localDay(date, in: timeZone),
            currency: currency,
            items: items,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: totalMinor,
            unassignedAmountLines: [],
            // 手动录入不走 LLM，但本地词表照样能按商家名和项目名判出分类，
            // 判不出就留 nil（下拉框显示"其他"），和以前完全一样。
            category: localCategory(merchantName: trimmedMerchant)
        )
    }

    private func localCategory(merchantName: String) -> ReceiptCategory? {
        let draft = ParsedReceipt(
            merchantName: merchantName,
            dateISO8601: "",
            currency: currency,
            items: items,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: []
        )
        // 走 Resolver 而不是裸词表：用户纠正过一次的商家，手动录入时也该认。
        return ReceiptCategoryResolver(
            classifier: DeepSeekReceiptCategoryClassifier(apiKey: ""),
            memory: UserDefaultsMerchantCategoryMemory()
        ).localCategory(for: draft)?.category
    }

    /// Clears every entry field so the next manual receipt starts blank. The
    /// view's @State view model can survive the push/pop cycle of the nested
    /// navigation, so without an explicit reset the previous receipt's items
    /// linger and never reconcile against a fresh total. Currency is kept for
    /// convenient back-to-back entries.
    func reset() {
        merchantName = ""
        totalText = ""
        itemName = ""
        itemAmountText = ""
        items = []
        errorMessage = nil
    }

    func displayString(for item: ParsedReceiptItem) -> String {
        Money(minorUnits: item.amountMinor, currency: currency).displayString
    }

    // A manual entry has no printed date. Use today at the place of entry.
    private static func localDay(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func parseMinorUnits(from text: String) -> Int? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "¥", with: "")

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
}
