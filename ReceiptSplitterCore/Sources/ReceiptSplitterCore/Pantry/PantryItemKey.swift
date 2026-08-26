import Foundation

/// 包装规格。`JAPAN NOODLE 25.39 OZ` → `.init(value: 25.39, unit: .oz)`。
///
/// 存在的理由：小票只给件数（`ReceiptItem.quantity`），没有重量维度。
/// 而营养估算要的是克数，所以规格得从行文本里捞。
public struct PackSize: Codable, Equatable, Hashable, Sendable {
    public enum Unit: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
        case oz, lb, g, kg          // 质量
        case floz, ml, l, gal, qt, pt  // 体积
        case ct, pk, ea             // 计数

        /// 一个单位换算成克。只有质量单位有值。
        var gramsPerUnit: Decimal? {
            switch self {
            case .oz: 28.349523125
            case .lb: 453.59237
            case .g: 1
            case .kg: 1000
            default: nil
            }
        }

        /// 一个单位换算成毫升。只有体积单位有值。
        var millilitersPerUnit: Decimal? {
            switch self {
            case .floz: 29.5735295625
            case .ml: 1
            case .l: 1000
            case .gal: 3785.411784
            case .qt: 946.352946
            case .pt: 473.176473
            default: nil
            }
        }
    }

    public let value: Decimal
    public let unit: Unit

    public init(value: Decimal, unit: Unit) {
        self.value = value
        self.unit = unit
    }

    /// 换算成克。**体积和计数单位一律返回 nil**——把加仑按密度 1 硬凑成克
    /// 会得到一个看着像真的假数，而牛奶、油、酱的密度差得远。密度是商品
    /// 档案该管的事，这里宁可没有。
    public var grams: Decimal? {
        unit.gramsPerUnit.map { $0 * value }
    }

    public var milliliters: Decimal? {
        unit.millilitersPerUnit.map { $0 * value }
    }
}

/// 一个商品跨小票的身份键。
///
/// **必须从 `sourceLineReference`（原始英文行）算，不能从 `ReceiptItem.name` 算。**
/// name 是 DeepSeek 翻译过的中文，LLM 翻译不确定：同一个 `HAVISTA SOY TOFU`
/// 两次扫可能得到不同中文，而且翻译会把规格整个吃掉
/// （`JAPAN NOODLE 25.39 OZ` → `日本面条`，25.39 OZ 没了）。
public struct PantryItemKey: Equatable, Hashable, Sendable {
    /// 严格键：保留 ORGANIC / KIRKLAND 这类限定词。同一 SKU 才相等。
    public let strict: String
    /// 宽松键：去掉品牌和限定词，收敛到「食物本身」。
    /// 有机菠菜和普通菠菜的营养是一回事，但它们是两个 SKU——
    /// 两个键都留着，用哪个由调用方按用途决定。
    public let loose: String
    public let packSize: PackSize?

    public init(strict: String, loose: String, packSize: PackSize?) {
        self.strict = strict
        self.loose = loose
        self.packSize = packSize
    }
}

public enum PantryItemKeyBuilder {
    /// 规格单位的书写变体 → 规范单位。
    /// 注意 `02`/`0Z`：热敏小票上 `OZ` 的 O 常被 OCR 读成数字 0
    /// （实测 `JAPAN NO0DLE 25.39 02`）。
    private static let unitAliases: [String: PackSize.Unit] = [
        "OZ": .oz, "OZS": .oz, "02": .oz, "0Z": .oz,
        "LB": .lb, "LBS": .lb, "#": .lb,
        "G": .g, "GM": .g, "GR": .g, "GRAM": .g, "GRAMS": .g, "克": .g,
        "KG": .kg, "KGS": .kg, "千克": .kg, "公斤": .kg,
        "FLOZ": .floz, "FL OZ": .floz,
        "ML": .ml, "毫升": .ml,
        "L": .l, "LTR": .l, "LITER": .l, "升": .l,
        "GAL": .gal, "GALLON": .gal,
        "QT": .qt, "QUART": .qt,
        "PT": .pt, "PINT": .pt,
        "CT": .ct, "COUNT": .ct,
        "PK": .pk, "PKG": .pk, "PACK": .pk,
        "EA": .ea, "EACH": .ea
    ]

    /// 品牌和营销限定词。宽松键里剔掉，让「KS ORG CHICKEN BREAST」和
    /// 「FOSTER FARMS CHICKEN BREAST」收敛到同一个食物。
    private static let qualifierTokens: Set<String> = [
        "KS", "KIRKLAND", "SIGNATURE", "GV", "GREAT", "VALUE", "365",
        "ORG", "ORGANIC", "NATURAL", "NAT", "FRESH", "PREMIUM", "SELECT",
        "CHOICE", "GRADE", "A", "BRAND", "STORE", "PRIVATE", "CLASSIC",
        "ORIGINAL", "FAMILY", "SIZE", "LARGE", "SMALL", "MEDIUM", "JUMBO",
        "FROZEN", "FRZN", "CHILLED", "RAW", "WHOLE", "HALF"
    ]

    /// 小票缩写 → 全称。宽松键上展开，好让 `CHKN BRST` 和
    /// `CHICKEN BREAST` 落到同一个键。**这张表注定补不完**，
    /// 收的是实测里真出现过的高频缩写，别指望它覆盖长尾。
    private static let abbreviations: [String: String] = [
        "CHKN": "CHICKEN", "CHK": "CHICKEN", "CKN": "CHICKEN",
        "BRST": "BREAST", "BNLS": "BONELESS", "SKNLS": "SKINLESS",
        "GRND": "GROUND", "GRD": "GROUND", "BF": "BEEF",
        "PRK": "PORK", "SLMN": "SALMON", "SHRMP": "SHRIMP",
        "PNT": "PEANUT", "BTR": "BUTTER", "BTTR": "BUTTER",
        "CRM": "CREAM", "CHZ": "CHEESE", "CHS": "CHEESE",
        "YOG": "YOGURT", "YGRT": "YOGURT", "MLK": "MILK",
        "VEG": "VEGETABLE", "VEGGIE": "VEGETABLE", "TOM": "TOMATO",
        "POT": "POTATO", "ONN": "ONION", "SCE": "SAUCE", "SAUC": "SAUCE",
        "JC": "JUICE", "WTR": "WATER", "BRD": "BREAD", "SPNCH": "SPINACH",
        "MUSH": "MUSHROOM", "MSHRM": "MUSHROOM", "AVO": "AVOCADO",
        "GRN": "GREEN", "RED": "RED", "YLW": "YELLOW", "WHT": "WHITE"
    ]

    /// 从一条商品记录算出身份键。
    ///
    /// - Parameters:
    ///   - sourceLine: 原始 OCR 行（`ReceiptItem.sourceLineReference`）。首选来源。
    ///   - fallbackName: 没有原始行时退回用的名字（手工录入的商品就只有这个）。
    public static func make(sourceLine: String?, fallbackName: String) -> PantryItemKey {
        let raw = (sourceLine?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? fallbackName
        var tokens = tokenize(raw.uppercased())

        let packSize = extractPackSize(&tokens)
        tokens = tokens.filter { !isNoiseToken($0) }
        tokens = tokens.map(repairOCRDigits)

        let strict = tokens.joined(separator: " ")

        var looseTokens = tokens.map { abbreviations[$0] ?? $0 }
        looseTokens = looseTokens.filter { !qualifierTokens.contains($0) }
        // 限定词全被剔光时（"ORGANIC WHOLE"），宽松键退回严格键，
        // 免得整条记录塌成空串跟别的空串错误合并。
        let loose = looseTokens.isEmpty ? strict : looseTokens.joined(separator: " ")

        return PantryItemKey(strict: strict, loose: loose, packSize: packSize)
    }

    // MARK: - 分词

    /// 按非字母数字切开，但保留词内的 `%`（`MILK 2%` 的 2% 是商品身份的一部分）
    /// 和小数点（规格数字 `25.39`）。
    private static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for ch in text {
            if ch.isLetter || ch.isNumber || ch == "." || ch == "%" {
                current.append(ch)
            } else {
                if !current.isEmpty { tokens.append(current); current = "" }
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
                     .filter { !$0.isEmpty }
    }

    // MARK: - 规格

    /// 找出「数字 + 单位」并把这两个 token 从数组里摘掉。
    /// 数字和单位可以连写（`16OZ`）也可以分开（`16 OZ`）。
    private static func extractPackSize(_ tokens: inout [String]) -> PackSize? {
        for index in tokens.indices {
            let token = tokens[index]

            // 连写：`16OZ` / `25.39OZ`
            if let split = splitNumberAndUnit(token), let unit = unitAliases[split.unit] {
                tokens.remove(at: index)
                return PackSize(value: split.value, unit: unit)
            }

            // 分开：`16` `OZ`
            guard let value = decimalValue(token), index + 1 < tokens.count else { continue }
            let next = tokens[index + 1]
            if let unit = unitAliases[next] {
                tokens.removeSubrange(index...(index + 1))
                return PackSize(value: value, unit: unit)
            }
        }
        return nil
    }

    private static func splitNumberAndUnit(_ token: String) -> (value: Decimal, unit: String)? {
        let digits = token.prefix { $0.isNumber || $0 == "." }
        guard !digits.isEmpty, digits.count < token.count else { return nil }
        let rest = String(token.dropFirst(digits.count))
        guard let value = decimalValue(String(digits)) else { return nil }
        return (value, rest)
    }

    private static func decimalValue(_ token: String) -> Decimal? {
        guard token.first?.isNumber == true,
              token.allSatisfy({ $0.isNumber || $0 == "." }),
              let value = Decimal(string: token), value > 0 else { return nil }
        return value
    }

    // MARK: - 噪声

    /// 价格、税标、纯数字编号——都不是商品身份的一部分。
    private static func isNoiseToken(_ token: String) -> Bool {
        // 单字母：小票税标（A/F/T/X/N/E）和 OCR 碎片。
        if token.count == 1, token.first?.isLetter == true { return true }
        // 带小数点的数字：价格（规格已经在上一步摘走了）。
        if token.contains("."), decimalValue(token) != nil { return true }
        // 纯数字：SKU / 商品编号 / 数量。`2%` 因为带 % 不会落进来。
        if token.allSatisfy(\.isNumber) { return true }
        return false
    }

    /// OCR 把字母读成形近数字是热敏小票的常态（实测 `NO0DLE`、`C0KE`）。
    /// **只在 token 本身以字母为主时替换**，免得把商品编号改坏。
    private static func repairOCRDigits(_ token: String) -> String {
        let letters = token.filter(\.isLetter).count
        guard letters >= 2, letters > token.filter(\.isNumber).count else { return token }
        return String(token.map { ch in
            switch ch {
            case "0": "O"
            case "1": "I"
            case "5": "S"
            default: ch
            }
        })
    }
}
