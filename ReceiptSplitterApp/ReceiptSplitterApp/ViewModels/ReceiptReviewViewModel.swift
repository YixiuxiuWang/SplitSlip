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
            unassignedAmountLines: [],
            category: receipt.category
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

    var hasTotalMismatch: Bool {
        validationIssues.contains { if case .totalMismatch = $0 { return true } else { return false } }
    }

    /// 合计与总额对不上时，金额为 0 的项目几乎都是 OCR 把价格整列/某格漏识了
    /// （票面有数字、Vision 没读出来），分账前需要先补全。平账时不打扰。
    func isItemAmountSuspect(at index: Int) -> Bool {
        guard hasTotalMismatch, parsedReceipt.items.indices.contains(index) else { return false }
        return parsedReceipt.items[index].amountMinor == 0
    }

    private var suspiciousItemCount: Int {
        guard hasTotalMismatch else { return 0 }
        return parsedReceipt.items.filter { $0.amountMinor == 0 }.count
    }

    /// 对账没过时的下一步提示——把"差多少"变成"该去改哪"。
    var reconciliationHint: String? {
        guard hasTotalMismatch else { return nil }
        if suspiciousItemCount > 0 {
            return "⚠️ 高亮项金额为 0，可能是漏识，请补全；并核对其余项目金额，使合计与总额一致后再分账。"
        }
        return "项目金额合计与总额对不上，请逐项核对金额（OCR 可能把某个数字读错），一致后才能继续分账。"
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
        return ItemIconProvider.icon(forName: item.name, sourceLine: item.sourceLine)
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

/// 商品名 → emoji 图标。英文整词匹配（防止 STEAK 命中 tea 这类子串误伤），
/// 中文子串匹配；表按"具体 → 泛化"排序，先命中先用（如 鸡蛋 在 鸡 之前、
/// 椰子水 在 水 之前）。
enum ItemIconProvider {
    /// 词表落空时的二级来源：翻译服务缓存里模型为该商品选的 emoji。
    /// 可注入便于测试；默认读本机翻译缓存。
    nonisolated(unsafe) static var cachedIconLookup: @Sendable (String) -> String? = { normalizedName in
        UserDefaultsReceiptItemTranslationCache().translation(forNormalizedName: normalizedName)?.icon
    }

    static func icon(for text: String) -> String {
        keywordIcon(for: text) ?? "🛒"
    }

    /// 优先级：内置词表 → 模型 emoji 缓存（按译名/原名查）→ 🛒
    static func icon(forName name: String, sourceLine: String?) -> String {
        if let keywordIcon = keywordIcon(for: "\(name) \(sourceLine ?? "")") {
            return keywordIcon
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty,
           let cached = cachedIconLookup(ReceiptItemTranslationService.normalizedKey(trimmedName)),
           !cached.isEmpty {
            return cached
        }
        return "🛒"
    }

    private static func keywordIcon(for text: String) -> String? {
        let normalized = text.lowercased()
        for entry in table {
            if entry.zh.contains(where: { normalized.contains($0) }) {
                return entry.emoji
            }
            if entry.en.contains(where: { containsWord($0, in: normalized) }) {
                return entry.emoji
            }
        }
        return nil
    }

    private struct Entry {
        let emoji: String
        let en: [String]
        let zh: [String]

        init(_ emoji: String, en: [String] = [], zh: [String] = []) {
            self.emoji = emoji
            self.en = en
            self.zh = zh
        }
    }

    private static let table: [Entry] = [
        // 具体饮品（必须先于 茶/水 等泛词）
        Entry("🧋", en: ["boba", "milk tea"], zh: ["奶茶"]),
        Entry("🥥", en: ["coconut", "coco"], zh: ["椰子", "椰汁", "椰青"]),
        Entry("☕️", en: ["coffee", "latte", "espresso", "americano", "cappuccino", "mocha"], zh: ["咖啡", "拿铁"]),
        // 具体水果（先于泛化的 fruit/水果）
        Entry("🫐", en: ["blueberry", "blueberries"], zh: ["蓝莓"]),
        Entry("🍌", en: ["banana", "bananas"], zh: ["香蕉"]),
        Entry("🍓", en: ["strawberry", "strawberries"], zh: ["草莓"]),
        Entry("🍇", en: ["grape", "grapes"], zh: ["葡萄", "提子"]),
        Entry("🍊", en: ["orange", "mandarin", "tangerine", "citrus"], zh: ["橙", "橘", "柑"]),
        Entry("🍉", en: ["watermelon"], zh: ["西瓜"]),
        Entry("🍑", en: ["peach"], zh: ["桃"]),
        Entry("🥭", en: ["mango"], zh: ["芒果"]),
        Entry("🍍", en: ["pineapple"], zh: ["菠萝", "凤梨"]),
        Entry("🥑", en: ["avocado"], zh: ["牛油果"]),
        Entry("🍋", en: ["lemon", "lime"], zh: ["柠檬"]),
        // 甜点要先于 蛋（蛋糕≠鸡蛋）
        Entry("🍰", en: ["cake", "cookie", "dessert", "pastry", "donut", "ice cream"], zh: ["蛋糕", "甜点", "饼干", "甜甜圈", "冰淇淋", "雪糕"]),
        Entry("🥚", en: ["egg", "eggs"], zh: ["鸡蛋", "鸭蛋", "皮蛋", "蛋"]),
        // 面包先于 面（面包≠面条）
        Entry("🍞", en: ["bread", "baguette", "croissant", "bun"], zh: ["面包", "吐司", "可颂"]),
        Entry("🥪", en: ["sandwich", "sub", "toast", "bagel"], zh: ["三明治"]),
        Entry("🍔", en: ["burger", "hamburger", "cheeseburger"], zh: ["汉堡"]),
        Entry("🍕", en: ["pizza"], zh: ["披萨", "比萨"]),
        // 饺子包子先于 水
        Entry("🥟", en: ["dumpling", "dumplings", "wonton", "potsticker"], zh: ["饺子", "水饺", "包子", "馄饨", "小笼包", "锅贴"]),
        Entry("🍜", en: ["noodle", "noodles", "ramen", "pho", "pasta", "spaghetti", "udon"], zh: ["面条", "拉面", "米粉", "河粉", "面"]),
        Entry("🍚", en: ["rice"], zh: ["米饭", "大米", "饭"]),
        // 肉类（整词匹配后 steak 不会再命中 tea）
        Entry("🥩", en: ["beef", "steak", "chuck", "pork", "loin", "rib", "ribs", "lamb", "brisket", "shank", "bacon", "ham"], zh: ["牛肉", "牛排", "牛肩", "牛腱", "牛腩", "猪肉", "猪排", "里脊", "五花", "羊肉", "培根", "火腿", "肉"]),
        Entry("🍗", en: ["chicken", "wing", "wings", "turkey", "drumstick"], zh: ["鸡", "鸭", "鹅"]),
        Entry("🍣", en: ["fish", "salmon", "shrimp", "sushi", "crab", "tuna", "tilapia", "seafood"], zh: ["鱼", "虾", "蟹", "寿司", "三文鱼", "海鲜"]),
        Entry("🥛", en: ["milk", "yogurt", "cream", "cheese", "butter"], zh: ["牛奶", "酸奶", "豆浆", "奶酪", "芝士", "黄油"]),
        Entry("🧈", en: ["tofu"], zh: ["豆腐"]),
        // 蔬菜
        Entry("🥦", en: ["broccoli", "cauliflower"], zh: ["西兰花", "花椰菜", "菜花"]),
        Entry("🥬", en: ["lettuce", "romaine", "spinach", "celery", "cabbage", "kale", "greens"], zh: ["生菜", "芹菜", "菠菜", "白菜", "青菜", "油菜", "韭菜", "香菜"]),
        Entry("🧅", en: ["onion", "shallot", "shallots", "scallion"], zh: ["洋葱", "葱"]),
        Entry("🧄", en: ["garlic"], zh: ["蒜"]),
        Entry("🥕", en: ["carrot", "carrots"], zh: ["胡萝卜"]),
        Entry("🥔", en: ["potato", "potatoes"], zh: ["土豆", "马铃薯", "红薯"]),
        Entry("🍅", en: ["tomato", "tomatoes"], zh: ["番茄", "西红柿"]),
        Entry("🌽", en: ["corn"], zh: ["玉米"]),
        Entry("🥒", en: ["cucumber", "zucchini"], zh: ["黄瓜", "西葫芦"]),
        Entry("🍄", en: ["mushroom", "mushrooms"], zh: ["蘑菇", "香菇", "金针菇", "菇"]),
        Entry("🫑", en: ["pepper", "peppers"], zh: ["青椒", "辣椒", "彩椒"]),
        Entry("🫛", en: ["bean", "beans", "edamame", "pea", "peas"], zh: ["法国豆", "四季豆", "豆角", "毛豆", "豌豆", "豆"]),
        Entry("🥗", en: ["salad"], zh: ["沙拉"]),
        Entry("🍎", en: ["apple", "fruit"], zh: ["苹果", "水果"]),
        // 酒水饮料（水放最后兜底）
        Entry("🍺", en: ["beer", "wine", "vodka", "whiskey", "cocktail"], zh: ["啤酒", "红酒", "白酒", "清酒", "酒"]),
        Entry("🍵", en: ["tea", "green tea", "grn tea"], zh: ["绿茶", "红茶", "乌龙", "茶"]),
        Entry("🥤", en: ["soda", "cola", "juice", "drink", "sprite", "gatorade"], zh: ["饮料", "果汁", "可乐", "汽水", "气泡水"]),
        Entry("💧", en: ["water", "wtr"], zh: ["矿泉水", "纯净水", "水"]),
        // 日用品
        Entry("🧻", en: ["tissue", "paper towel", "toilet paper", "napkin"], zh: ["纸巾", "抽纸", "卷纸", "厨房纸"]),
        Entry("🧴", en: ["detergent", "soap", "shampoo", "lotion", "sanitizer"], zh: ["洗衣液", "洗发水", "沐浴露", "洗手液", "洗洁精"])
    ]

    private static func containsWord(_ keyword: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: keyword)
        let pattern = #"(^|[^a-z0-9])"# + escaped + #"([^a-z0-9]|$)"#
        return text.range(of: pattern, options: .regularExpression) != nil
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
