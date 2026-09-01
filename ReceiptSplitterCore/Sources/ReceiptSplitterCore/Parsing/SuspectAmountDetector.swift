import Foundation

/// 某一项金额为什么可疑。校对页据此标红并给出「该去改哪」的提示。
/// 展示文案留在 App 层，Core 只负责判定。
public enum SuspectAmountReason: String, Codable, Equatable, Sendable, CaseIterable {
    /// 金额为 0：票面印了数字，OCR 整格漏识。
    case missingAmount
    /// 金额取自商品名里的规格数字（"JAPAN NOODLE 25.39 OZ" → 25.39）。
    /// 真价格多半被淡墨吞掉了，模型退而抓了名字里唯一的数字。
    case sizeNumberAsAmount
    /// 原始 OCR 行里该金额是没有整数位的裸小数（".59"），首位数字疑似缺失。
    case missingLeadingDigit
    /// 价格列里这个金额的**框宽和它的字符数对不上**：OCR 框住了完整的墨迹，
    /// 却只吐出了其中几个字符，说明有字符被丢掉了（"3.59" 只读出 "59"）。
    case droppedAmountCharacters
}

/// 判定「这个金额不像是从票面读出来的」。
///
/// 起因是一张 Hawaii Supermarket 的淡墨小票：热敏头把价格列每个数的**首位**
/// 印虚了，`6.99` 的 6 整个丢失后，`JAPAN NOODLE 25.39 OZ` 这一行只剩规格
/// 数字，模型就把 25.39 当成了价格；`3.59` 丢了首位变成 0.59。两个都是非零
/// 的"合理"数字，旧的 `amountMinor == 0` 判据一个都抓不到，用户只看到一个
/// $15.40 的缺口却没有任何指向。
public enum SuspectAmountDetector {
    /// 包装规格单位。刻意不收单字母 `G`/`L` 和小票税标常用字母
    /// （A/F/T/X/N/E），避免把 "3.59 A" 这种「价格 + 税标」误判成规格。
    private static let sizeUnits = [
        "OZS", "OZ", "FLOZ", "FL OZ", "LBS", "LB", "PKG", "PK", "CT",
        "GAL", "QT", "PT", "KG", "GM", "GR", "ML", "CL"
    ]

    /// 行尾「数字 + 规格单位」里的那个数字（"JAPAN NOODLE 25.39 OZ" → 2539）。
    ///
    /// **只在该数字是整行最后一个数字时返回**——那正是「价格没读到、取价逻辑
    /// 退而抓走规格数字」的情形。行里若还有更靠后的数字（"COKE 2 L 3.49"、
    /// "0.64 LB @ $0.59/LB"），说明真价格还在，绝不误伤。
    public static func trailingSizeNumberMinor(in text: String) -> Int? {
        guard let numberRegex = try? NSRegularExpression(pattern: #"\d+(?:\.\d{1,2})?"#) else { return nil }
        let full = NSRange(text.startIndex..., in: text)
        let matches = numberRegex.matches(in: text, range: full)
        guard let last = matches.last, let numberRange = Range(last.range, in: text) else { return nil }

        // 该数字之后必须紧跟规格单位（允许空格），单位后不能再接字母，
        // 免得 "16 OZS" 之外把 "2 PTS"、"5 CTN" 之类当成同一个单位前缀。
        let tail = text[numberRange.upperBound...].trimmingCharacters(in: .whitespaces).uppercased()
        guard sizeUnits.contains(where: { unit in
            guard tail.hasPrefix(unit) else { return false }
            let rest = tail.dropFirst(unit.count)
            return rest.first.map { !$0.isLetter } ?? true
        }) else { return nil }

        return minorUnits(from: String(text[numberRange]))
    }

    /// 整行只有一个包装规格单位——OCR 把 "25.39 OZ" 拆成两块时的后半截。
    /// `OCRRowComposer` 缝合孤儿金额时据此把单位一并带回，别让规格数字
    /// 丢了单位后伪装成价格。
    public static func isSizeUnitOnly(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .uppercased()
        return sizeUnits.contains(trimmed)
    }

    /// 原始 OCR 行里是否存在没有整数位的裸小数（".59"）——首位数字缺失的直接证据。
    /// 要求小数点前既不是数字也不是另一个点，才不会把 "25.39" 的 ".39" 算进来。
    public static func containsBareDecimalToken(in text: String) -> Bool {
        bareDecimalMinor(in: text) != nil
    }

    /// 裸小数的分值（".59" → 59）。没有则返回 nil。
    public static func bareDecimalMinor(in text: String) -> Int? {
        guard let range = text.range(of: #"(?<![\d.])\.\d{1,2}(?![\d])"#, options: .regularExpression) else {
            return nil
        }
        let digits = text[range].dropFirst()
        let padded = digits.count == 1 ? digits + "0" : digits
        return Int(padded)
    }

    // MARK: - 几何：框宽与字符数对不上

    /// 少于这个样本数就不做几何判定——校准不出这张票的基准字宽，宁可不报。
    private static let minimumCalibrationSamples = 4
    /// 每字符宽度超过基准这个倍数就判定"丢了字符"。实测淡墨票上丢两个字符的
    /// token 是基准的 2.0 倍，而正常 token 最多 1.3 倍，1.6 两边都留足余量。
    private static let droppedCharacterWidthRatio = 1.6

    /// 找出「价格列 token 的框宽与它的字符数对不上」的行，返回这些行的文本。
    ///
    /// 依据：小票是等宽字体，同一张票里每个字符的框宽几乎恒定。ML Kit 在淡墨
    /// 票上会**框住完整的墨迹、却只认出其中几个字符**——真实案例是 `3.59` 的框
    /// 横跨 0.605→0.654（和 `3.99`、`0,49` 一模一样宽），只吐出了 `59`，每字符
    /// 宽度因此是全票基准的 2 倍。这是"字符被丢掉"的硬证据，而且纯几何、
    /// 不依赖读出来的字形对不对。
    public static func rowTextsWithDroppedAmountCharacters(in layout: OCRLayout) -> Set<String> {
        let rows = OCRRowComposer.groupedRows(from: layout.lines)
        let candidates: [(rowIndex: Int, line: OCRLine)] = rows.enumerated().compactMap { rowIndex, segments in
            guard let token = segments.last(where: isAmountColumnToken) else { return nil }
            return (rowIndex, token)
        }

        // 基准只用 3 个字符以上的 token 校准：1~2 个字符的 token 本身就可能是
        // 被拆开的半截，拿它当基准会把标准带偏。
        let baseline = candidates
            .map(\.line)
            .filter { $0.text.count >= 3 }
            .map { $0.width / Double($0.text.count) }
            .sorted()
        guard baseline.count >= minimumCalibrationSamples else { return [] }
        let median = baseline[baseline.count / 2]
        guard median > 0 else { return [] }

        var suspectRowTexts: Set<String> = []
        for candidate in candidates {
            let widthPerCharacter = candidate.line.width / Double(candidate.line.text.count)
            guard widthPerCharacter > median * droppedCharacterWidthRatio else { continue }
            let text = rows[candidate.rowIndex]
                .map { $0.text.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !text.isEmpty { suspectRowTexts.insert(text) }
        }
        return suspectRowTexts
    }

    /// 价格列里的纯数字 token：只含数字和小数点/逗号，且落在票面右半边。
    private static func isAmountColumnToken(_ line: OCRLine) -> Bool {
        guard line.x > 0.5, line.width > 0 else { return false }
        let text = line.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return false }
        return text.allSatisfy { $0.isNumber || $0 == "." || $0 == "," }
            && text.contains(where: \.isNumber)
    }

    /// 一项金额可疑的全部理由（可能多条）。`isReceiptReconciled` 为真时
    /// 一律不报——账平了就别打扰用户。
    ///
    /// `droppedCharacterRowTexts` 由 `rowTextsWithDroppedAmountCharacters` 算出，
    /// 没有 OCR 几何数据（手工录入、历史账单）时传空集即可。
    public static func reasons(
        for item: ParsedReceiptItem,
        isReceiptReconciled: Bool,
        droppedCharacterRowTexts: Set<String> = []
    ) -> [SuspectAmountReason] {
        guard !isReceiptReconciled else { return [] }
        var reasons: [SuspectAmountReason] = []

        if item.amountMinor == 0 {
            reasons.append(.missingAmount)
        } else {
            // 缝合会把相邻行接到一起，所以用 contains 而不是相等来匹配。
            if droppedCharacterRowTexts.contains(where: { item.sourceLine.contains($0) }) {
                reasons.append(.droppedAmountCharacters)
            }
            if trailingSizeNumberMinor(in: sizeSearchText(for: item)) == item.amountMinor {
                reasons.append(.sizeNumberAsAmount)
            }
            // 认定条件是「金额正好等于那个裸小数」，而不是「金额很小」。
            // 两种取值都要认：模型直接读成 0.59（== bare），以及本地兜底正则
            // 曾把 ".59" 错当成 "59" 算成 $59.00（== bare * 100）。用相等而非
            // 阈值判定，也顺带保证了真实的 0.38、0.49 这类小额不被误伤——
            // 它们的原始行里根本没有裸小数。
            if let bare = bareDecimalMinor(in: item.sourceLine),
               item.amountMinor == bare || item.amountMinor == bare * 100 {
                reasons.append(.missingLeadingDigit)
            }
        }

        return reasons
    }

    /// 规格数字优先在原始 OCR 行里找；模型没给行号时 sourceLine 会退化成
    /// 商品名，这时就在名字里找。
    private static func sizeSearchText(for item: ParsedReceiptItem) -> String {
        let trimmed = item.sourceLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? item.name : item.sourceLine
    }

    private static func minorUnits(from text: String) -> Int? {
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let whole = Int(parts[0]) else { return nil }
        guard parts.count == 2 else { return whole * 100 }
        let fractionText = parts[1].count == 1 ? parts[1] + "0" : parts[1]
        guard let fraction = Int(fractionText) else { return nil }
        return whole * 100 + fraction
    }
}
