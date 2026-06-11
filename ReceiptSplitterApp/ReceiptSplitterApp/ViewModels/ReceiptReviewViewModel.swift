import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class ReceiptReviewViewModel {
    enum SummaryField: Equatable, Hashable {
        case discount
        case tax
        case tip
        case total

        var title: String {
            switch self {
            case .discount:
                return "优惠 / Coupon"
            case .tax:
                return "税费"
            case .tip:
                return "小费/费用"
            case .total:
                return "总额"
            }
        }

        var isEmphasized: Bool {
            self == .total
        }
    }

    static let summaryFieldsInDisplayOrder: [SummaryField] = [.discount, .tax, .tip, .total]

    var parsedReceipt: ParsedReceipt
    private var itemRowIDs: [UUID]

    init(parsedReceipt: ParsedReceipt) {
        self.parsedReceipt = Self.localizedReceipt(parsedReceipt)
        self.itemRowIDs = parsedReceipt.items.map { _ in UUID() }
    }

    init(receipt: Receipt, items: [ReceiptItem]) {
        self.parsedReceipt = ParsedReceipt(
            merchantName: receipt.merchantName,
            dateISO8601: Self.isoDateFormatter.string(from: receipt.date),
            currency: receipt.currency,
            items: items.map { item in
                ParsedReceiptItem(
                    name: ReceiptItemNameLocalizer.displayName(for: item.name, sourceLine: item.sourceLineReference),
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
        self.itemRowIDs = items.map { _ in UUID() }
    }

    var itemRowIdentifiers: [UUID] {
        itemRowIDs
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

    var validationDetailMessage: String? {
        for issue in validationIssues {
            if case .totalMismatch = issue {
                let itemTotal = parsedReceipt.items.reduce(0) { $0 + $1.amountMinor }
                let expected = itemTotal + parsedReceipt.taxMinor + parsedReceipt.tipMinor - parsedReceipt.discountMinor
                return "项目 \(moneyText(itemTotal)) - 优惠 \(moneyText(parsedReceipt.discountMinor)) + 税费 \(moneyText(parsedReceipt.taxMinor)) + 小费/费用 \(moneyText(parsedReceipt.tipMinor)) = \(moneyText(expected))，总额 \(moneyText(parsedReceipt.totalMinor))"
            }
        }
        return nil
    }

    func amountText(for minorUnits: Int) -> String {
        let absoluteMinorUnits = abs(minorUnits)
        let major = absoluteMinorUnits / 100
        let minor = absoluteMinorUnits % 100
        let sign = minorUnits < 0 ? "-" : ""
        return "\(sign)\(major).\(minor < 10 ? "0\(minor)" : "\(minor)")"
    }

    private func moneyText(_ minorUnits: Int) -> String {
        Money(minorUnits: minorUnits, currency: parsedReceipt.currency).displayString
    }

    func amountText(for field: SummaryField) -> String {
        switch field {
        case .discount:
            return amountText(for: parsedReceipt.discountMinor)
        case .tax:
            return amountText(for: parsedReceipt.taxMinor)
        case .tip:
            return amountText(for: parsedReceipt.tipMinor)
        case .total:
            return amountText(for: parsedReceipt.totalMinor)
        }
    }

    func updateSummaryAmount(_ field: SummaryField, text: String) {
        switch field {
        case .discount:
            updateDiscountAmount(text: text)
        case .tax:
            updateTaxAmount(text: text)
        case .tip:
            updateTipAmount(text: text)
        case .total:
            updateTotalAmount(text: text)
        }
    }

    func itemIcon(at index: Int) -> String {
        guard parsedReceipt.items.indices.contains(index) else { return "🛒" }
        let item = parsedReceipt.items[index]
        return Self.itemIcon(for: "\(item.name) \(item.sourceLine)")
    }

    func itemName(at index: Int) -> String {
        guard parsedReceipt.items.indices.contains(index) else { return "" }
        return parsedReceipt.items[index].name
    }

    func itemSourceLine(at index: Int) -> String {
        guard parsedReceipt.items.indices.contains(index) else { return "" }
        return parsedReceipt.items[index].sourceLine
    }

    func itemAmountMinor(at index: Int) -> Int {
        guard parsedReceipt.items.indices.contains(index) else { return 0 }
        return parsedReceipt.items[index].amountMinor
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
        itemRowIDs.append(UUID())
    }

    func removeItem(at index: Int) {
        guard parsedReceipt.items.indices.contains(index) else { return }
        parsedReceipt.items.remove(at: index)
        if itemRowIDs.indices.contains(index) {
            itemRowIDs.remove(at: index)
        }
    }

    func convertUnassignedLineToItem(at index: Int) {
        guard parsedReceipt.unassignedAmountLines.indices.contains(index) else { return }
        let line = parsedReceipt.unassignedAmountLines.remove(at: index)
        let extracted = Self.extractAmount(fromLine: line)
        parsedReceipt.items.append(
            ParsedReceiptItem(
                name: ReceiptItemNameLocalizer.displayName(for: extracted.name.isEmpty ? line : extracted.name, sourceLine: line),
                quantity: 1,
                amountMinor: extracted.amountMinor ?? 0,
                sourceLine: line
            )
        )
        itemRowIDs.append(UUID())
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

    private static func itemIcon(for text: String) -> String {
        let normalized = text.lowercased()
        let mappings: [(keywords: [String], icon: String)] = [
            (["coffee", "latte", "espresso", "americano", "cappuccino", "mocha", "咖啡", "拿铁"], "☕️"),
            (["tea", "boba", "milk tea", "奶茶"], "🧋"),
            (["milk", "yogurt", "豆浆", "牛奶", "酸奶"], "🥛"),
            (["sandwich", "sub", "toast", "bread", "bagel", "三明治", "面包", "吐司"], "🥪"),
            (["burger", "hamburger", "cheeseburger", "汉堡"], "🍔"),
            (["pizza", "披萨"], "🍕"),
            (["noodle", "ramen", "pho", "pasta", "面", "拉面", "粉"], "🍜"),
            (["rice", "bowl", "fried rice", "饭", "米饭", "盖饭"], "🍚"),
            (["dumpling", "bao", "bun", "包子", "饺子", "小笼包"], "🥟"),
            (["chicken", "wing", "鸡"], "🍗"),
            (["beef", "steak", "pork", "肉"], "🥩"),
            (["fish", "salmon", "sushi", "鱼", "寿司"], "🍣"),
            (["salad", "greens", "lettuce", "沙拉"], "🥗"),
            (["apple", "banana", "orange", "fruit", "水果"], "🍎"),
            (["cake", "cookie", "dessert", "ice cream", "蛋糕", "甜点", "冰淇淋"], "🍰"),
            (["beer", "wine", "cocktail", "酒"], "🍺"),
            (["water", "soda", "juice", "cola", "drink", "饮料", "果汁", "可乐"], "🥤")
        ]

        return mappings.first { mapping in
            mapping.keywords.contains { normalized.contains($0) }
        }?.icon ?? "🛒"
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
            return "小费/费用"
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

    private static func localizedReceipt(_ receipt: ParsedReceipt) -> ParsedReceipt {
        var localized = receipt
        localized.items = receipt.items.map { item in
            ParsedReceiptItem(
                name: ReceiptItemNameLocalizer.displayName(for: item.name, sourceLine: item.sourceLine),
                quantity: item.quantity,
                amountMinor: item.amountMinor,
                sourceLine: item.sourceLine
            )
        }
        return localized
    }
}

enum ReceiptItemNameLocalizer {
    /// Chinese display names now come from ReceiptItemTranslationService; this
    /// only guards against blank names by falling back to the OCR source line.
    static func displayName(for name: String, sourceLine: String?) -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? (sourceLine ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : trimmedName
    }
}
