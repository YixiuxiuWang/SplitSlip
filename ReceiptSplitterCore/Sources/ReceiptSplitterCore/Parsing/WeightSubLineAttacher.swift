import Foundation

/// 把「按磅副行」的重量配回它所属的商品。
///
/// 称重商品（肉、生鲜——也正是蛋白质的来源）的重量**不印在商品行上**，
/// 而是印在紧随其后的一行：
///
/// ```
/// ERSIAN CUCUMBER      0.38     ← 商品行，只有金额
/// 0.64 LB $0.59/LB              ← 副行，重量在这里
/// ```
///
/// 模型只按「一行一个商品」抽取，这条副行既不是商品也不是金额，
/// 就被整条丢掉了。丢掉之后**没有任何地方能把克数找回来**——
/// 商品名里没有规格，票面别处也不再印一次。所以它必须在解析时就配好、存下来。
public enum WeightSubLineAttacher {
    /// 能出现在按磅副行里的重量单位。刻意只收重量单位：
    /// 副行的语义就是「买了多少重量 × 单价」，收体积或计数单位只会招误判。
    private static let weightUnits: [String: PackSize.Unit] = [
        "LB": .lb, "LBS": .lb, "#": .lb,
        "KG": .kg, "KGS": .kg,
        "OZ": .oz, "OZS": .oz,
        "G": .g
    ]

    /// 判定一行是不是纯粹的按磅副行，是就返回它的重量。
    ///
    /// 判据刻意收得很紧——**整行必须只有「重量 + 单价」**，
    /// 而且单价的分母单位要和重量单位一致（`0.64 LB … /LB`）。
    /// 商品行里凑巧出现两个数字的情况很多，没有「/单位」这个结构信号就会误伤。
    ///
    /// 认得的版式：
    /// - `0.64 LB $0.59/LB`（Hawaii Supermarket，无 @）
    /// - `2.35 lb @ $1.99/lb`（Costco / Safeway）
    /// - `1.24 LB @ 3.99 / LB`
    public static func weight(inSubLine text: String) -> PackSize? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // OCR 常把小数点读成逗号（实测 `CILANTRO 0,49`），统一成点再匹配。
        let normalized = trimmed.replacingOccurrences(of: ",", with: ".")
        let pattern = #"^(\d+(?:\.\d+)?)\s*([A-Za-z#]{1,3})\s*@?\s*\$?\s*\d+(?:\.\d+)?\s*/\s*([A-Za-z#]{1,3})\.?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)),
              match.numberOfRanges == 4,
              let valueRange = Range(match.range(at: 1), in: normalized),
              let unitRange = Range(match.range(at: 2), in: normalized),
              let perUnitRange = Range(match.range(at: 3), in: normalized) else { return nil }

        let unitText = String(normalized[unitRange]).uppercased()
        let perUnitText = String(normalized[perUnitRange]).uppercased()
        guard let unit = weightUnits[unitText],
              let perUnit = weightUnits[perUnitText],
              unit == perUnit,
              let value = Decimal(string: String(normalized[valueRange])),
              value > 0 else { return nil }

        return PackSize(value: value, unit: unit)
    }

    /// 给每个商品配上紧跟在它下一行的重量。
    ///
    /// 按 `sourceLine` 在原始行里定位商品，然后只看**紧邻的下一行**。
    /// 已经配过的行会被消费掉，这样同一张票上买两条一样的东西时，
    /// 第二条不会去抢第一条的副行。
    public static func attaching(_ receipt: ParsedReceipt, ocrTextLines: [String]) -> ParsedReceipt {
        guard !ocrTextLines.isEmpty else { return receipt }

        let rows = ocrTextLines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var consumed = Set<Int>()
        var updated = receipt
        var didAttach = false

        for index in updated.items.indices where updated.items[index].weight == nil {
            let sourceLine = updated.items[index].sourceLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sourceLine.isEmpty,
                  let rowIndex = matchingRowIndex(for: sourceLine, in: rows, excluding: consumed),
                  rowIndex + 1 < rows.count,
                  let weight = weight(inSubLine: rows[rowIndex + 1]) else { continue }

            consumed.insert(rowIndex)
            updated.items[index].weight = weight
            didAttach = true
        }

        return didAttach ? updated : receipt
    }

    /// 先要精确相等，退而求其次才用包含关系——归一化过程会动商品行的文本
    /// （去税标、补空格），精确匹配不一定命中。
    private static func matchingRowIndex(for sourceLine: String, in rows: [String], excluding consumed: Set<Int>) -> Int? {
        if let exact = rows.indices.first(where: { !consumed.contains($0) && rows[$0] == sourceLine }) {
            return exact
        }
        return rows.indices.first {
            !consumed.contains($0) && !rows[$0].isEmpty &&
            (rows[$0].contains(sourceLine) || sourceLine.contains(rows[$0]))
        }
    }
}
