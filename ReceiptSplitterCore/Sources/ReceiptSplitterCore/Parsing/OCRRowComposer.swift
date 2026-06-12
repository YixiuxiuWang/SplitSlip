import Foundation

public enum OCRRowComposer {
    /// 同行判定：两个文本框竖直区间的重叠 ≥ 较矮者高度的 45%。
    /// 相比固定 y 容差，这对"长票行距小"（防相邻行合并）和"纸面卷曲导致
    /// 同行盒子上下错位"（防同行被拆）都更稳。
    private static let rowOverlapRatio = 0.45

    /// 把 OCR 碎块按视觉行分组（行内按 x 从左到右）。行的竖直范围随成员
    /// 加入取交集收缩，避免倾斜时链式吞并相邻行。
    public static func groupedRows(from lines: [OCRLine]) -> [[OCRLine]] {
        struct Indexed {
            let line: OCRLine
            let index: Int
        }

        let ordered = lines.enumerated()
            .map { Indexed(line: $0.element, index: $0.offset) }
            .sorted { lhs, rhs in
                let lhsTop = lhs.line.y + lhs.line.height
                let rhsTop = rhs.line.y + rhs.line.height
                if lhsTop != rhsTop { return lhsTop > rhsTop }
                if lhs.line.x != rhs.line.x { return lhs.line.x < rhs.line.x }
                return lhs.index < rhs.index
            }

        var rows: [[Indexed]] = []
        var rowRanges: [(low: Double, high: Double)] = []
        for entry in ordered {
            let lineLow = entry.line.y
            let lineHigh = entry.line.y + entry.line.height
            if let rowIndex = rowRanges.indices.last {
                let range = rowRanges[rowIndex]
                let overlap = min(range.high, lineHigh) - max(range.low, lineLow)
                let minHeight = min(range.high - range.low, lineHigh - lineLow)
                let sameRow = minHeight > 0
                    ? overlap >= minHeight * rowOverlapRatio
                    : overlap >= 0 && lineLow == range.low
                if sameRow {
                    rows[rowIndex].append(entry)
                    rowRanges[rowIndex] = (max(range.low, lineLow), min(range.high, lineHigh))
                    continue
                }
            }
            rows.append([entry])
            rowRanges.append((lineLow, lineHigh))
        }

        return rows.map { row in
            row.sorted { lhs, rhs in
                if lhs.line.x != rhs.line.x { return lhs.line.x < rhs.line.x }
                return lhs.index < rhs.index
            }
            .map(\.line)
        }
    }

    /// Joins OCR segments that sit on the same visual row into one text line in
    /// reading order, so "CA REDEMP VA" and its price column "0.60" become a
    /// single self-contained line.
    public static func composedRows(from lines: [OCRLine]) -> [String] {
        let texts = groupedRows(from: lines)
            .map { segments in
                segments
                    .map { $0.text.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
            }
            .filter { !$0.isEmpty }
        return stitchingOrphanAmounts(into: texts)
    }

    /// 纸面卷曲严重时价格盒子可能掉出本行：单独成行的"纯金额"行缝合回
    /// 相邻缺价格的文字行（优先上一行，其次下一行）。
    static func stitchingOrphanAmounts(into rows: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        while index < rows.count {
            let row = rows[index]
            if isAmountOnly(row) {
                if let previous = result.last, !isAmountOnly(previous), !hasTrailingAmount(previous) {
                    result[result.count - 1] = previous + " " + row
                    index += 1
                    continue
                }
                if index + 1 < rows.count, !isAmountOnly(rows[index + 1]), !hasTrailingAmount(rows[index + 1]) {
                    result.append(rows[index + 1] + " " + row)
                    index += 2
                    continue
                }
            }
            result.append(row)
            index += 1
        }
        return result
    }

    private static func isAmountOnly(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.range(
            of: #"^\(?[-+]?[$¥￥]?\d{1,3}(,\d{3})*(\.\d{1,2})?\s*-?\)?$"#,
            options: .regularExpression
        ) != nil
    }

    private static func hasTrailingAmount(_ text: String) -> Bool {
        text.range(of: #"\d+(\.\d{1,2})?\s*-?\s*$"#, options: .regularExpression) != nil
    }
}
