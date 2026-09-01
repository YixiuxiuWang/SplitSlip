import Foundation

public enum OCRRowComposer {
    private static let rowOverlapRatio = 0.45
    private static let minimumSlopeSampleWidth = 0.04
    private static let minimumSlopeMagnitude = 0.002
    private static let maximumSlopeMagnitude = 0.08
    private static let localSlopeRadius = 0.03
    private static let localSlopeSampleLimit = 7
    private static let minimumLocalSlopeSamples = 3
    private static let projectionReferenceX = 0.5
    private static let maximumSlantInflationRatio = 0.65

    private struct VerticalRange {
        let low: Double
        let high: Double
    }

    private struct SlopeSample {
        let centerY: Double
        let slope: Double
        let index: Int
    }

    private struct IndexedLine {
        let line: OCRLine
        let index: Int
        let range: VerticalRange
    }

    public static func groupedRows(from lines: [OCRLine]) -> [[OCRLine]] {
        let slopeSamples = lines.enumerated().compactMap { entry -> SlopeSample? in
            let (index, line) = entry
            guard line.width >= minimumSlopeSampleWidth, isReliableSlope(line.slope) else {
                return nil
            }
            return SlopeSample(
                centerY: line.y + line.height / 2,
                slope: line.slope,
                index: index
            )
        }

        let ranges = lines.map { groupingRange(for: $0, slopeSamples: slopeSamples) }
        let ordered = lines.enumerated().map { entry -> IndexedLine in
            let (index, line) = entry
            return IndexedLine(line: line, index: index, range: ranges[index])
        }.sorted { lhs, rhs in
            if lhs.range.high != rhs.range.high { return lhs.range.high > rhs.range.high }
            if lhs.line.x != rhs.line.x { return lhs.line.x < rhs.line.x }
            return lhs.index < rhs.index
        }

        var rows: [[IndexedLine]] = []
        var rowRanges: [VerticalRange] = []
        for entry in ordered {
            let lineLow = entry.range.low
            let lineHigh = entry.range.high
            if let rowIndex = rowRanges.indices.last {
                let range = rowRanges[rowIndex]
                let overlap = min(range.high, lineHigh) - max(range.low, lineLow)
                let minHeight = min(range.high - range.low, lineHigh - lineLow)
                let sameRow = minHeight > 0
                    ? overlap >= minHeight * rowOverlapRatio
                    : overlap >= 0 && lineLow == range.low
                if sameRow {
                    rows[rowIndex].append(entry)
                    rowRanges[rowIndex] = VerticalRange(
                        low: max(range.low, lineLow),
                        high: min(range.high, lineHigh)
                    )
                    continue
                }
            }
            rows.append([entry])
            rowRanges.append(entry.range)
        }

        return rows.map { row in
            row.sorted { lhs, rhs in
                if lhs.line.x != rhs.line.x { return lhs.line.x < rhs.line.x }
                return lhs.index < rhs.index
            }
            .map(\.line)
        }
    }

    private static func groupingRange(
        for line: OCRLine,
        slopeSamples: [SlopeSample]
    ) -> VerticalRange {
        guard let localSlope = localSlope(for: line, samples: slopeSamples) else {
            return VerticalRange(low: line.tightLow, high: line.tightHigh)
        }

        let xCenter = line.x + line.width / 2
        let yCenter = line.y + line.height / 2
        let projectedCenterY = yCenter - localSlope * (xCenter - projectionReferenceX)
        let effectiveSlope = isReliableSlope(line.slope) ? line.slope : localSlope
        let slantInflation = min(
            abs(effectiveSlope) * line.width,
            line.height * maximumSlantInflationRatio
        )
        let tightHeight = line.height - slantInflation
        return VerticalRange(
            low: projectedCenterY - tightHeight / 2,
            high: projectedCenterY + tightHeight / 2
        )
    }

    private static func localSlope(for line: OCRLine, samples: [SlopeSample]) -> Double? {
        let targetCenterY = line.y + line.height / 2
        let nearest = samples.map { sample in
            (sample: sample, distance: abs(sample.centerY - targetCenterY))
        }
        .filter { $0.distance <= localSlopeRadius }
        .sorted { lhs, rhs in
            if lhs.distance != rhs.distance { return lhs.distance < rhs.distance }
            return lhs.sample.index < rhs.sample.index
        }
        .prefix(localSlopeSampleLimit)
        .map { $0.sample.slope }

        guard nearest.count >= minimumLocalSlopeSamples else { return nil }
        let sorted = nearest.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    private static func isReliableSlope(_ slope: Double) -> Bool {
        let magnitude = abs(slope)
        return magnitude >= minimumSlopeMagnitude && magnitude < maximumSlopeMagnitude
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
                    // 下一行若只剩一个规格单位（"OZ"、"LB"），说明这个"孤儿金额"
                    // 其实是商品名里的包装规格被拆行了，得连单位一起缝回去。
                    // 只缝数字会得到 "JAPAN NOODLE 25.39"，规格守卫再也认不出它
                    // 是规格而非价格。
                    if index + 1 < rows.count, isSizeUnitOnly(rows[index + 1]) {
                        result[result.count - 1] = previous + " " + row + " " + rows[index + 1].trimmingCharacters(in: .whitespaces)
                        index += 2
                        continue
                    }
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

    /// 整行只有一个包装规格单位（OCR 把 "25.39 OZ" 拆成两块时的后半截）。
    private static func isSizeUnitOnly(_ text: String) -> Bool {
        SuspectAmountDetector.isSizeUnitOnly(text)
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
