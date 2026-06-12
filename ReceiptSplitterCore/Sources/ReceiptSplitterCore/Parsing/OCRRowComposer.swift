import Foundation

public enum OCRRowComposer {
    /// Upper bound for row grouping; the effective tolerance adapts to the
    /// receipt's actual text size via `adaptiveRowTolerance(for:)`.
    public static let defaultRowTolerance = 0.02
    public static let minimumRowTolerance = 0.004

    /// Long receipts photographed in one frame have tiny normalized line
    /// heights — neighboring printed lines can sit ~0.02 apart, the same as a
    /// fixed tolerance, which merges them and scrambles names/prices. Scale
    /// the tolerance with the median glyph height instead.
    public static func adaptiveRowTolerance(for lines: [OCRLine]) -> Double {
        let heights = lines.map(\.height).filter { $0 > 0 }.sorted()
        guard !heights.isEmpty else { return defaultRowTolerance }
        let median = heights[heights.count / 2]
        return min(defaultRowTolerance, max(minimumRowTolerance, median * 0.6))
    }

    public static func composedRows(from lines: [OCRLine]) -> [String] {
        composedRows(from: lines, rowTolerance: adaptiveRowTolerance(for: lines))
    }

    /// Joins OCR segments that sit on the same visual row into one text line in
    /// reading order, so "CA REDEMP VA" and its price column "0.60" become a
    /// single self-contained line. Input must already be sorted top-to-bottom
    /// then left-to-right.
    public static func composedRows(from lines: [OCRLine], rowTolerance: Double) -> [String] {
        var rows: [[OCRLine]] = []
        var anchorY: Double?
        for line in lines {
            if let anchorY, abs(line.y - anchorY) <= rowTolerance, !rows.isEmpty {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
                anchorY = line.y
            }
        }

        return rows
            .map { segments in
                segments
                    .map { $0.text.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
            }
            .filter { !$0.isEmpty }
    }
}
