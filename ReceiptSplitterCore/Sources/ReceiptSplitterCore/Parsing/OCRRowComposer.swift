import Foundation

public enum OCRRowComposer {
    /// Matches OCRLayoutSorter's row tolerance so composed rows reproduce the
    /// same visual-row grouping the sorter used for ordering.
    public static let defaultRowTolerance = 0.02

    /// Joins OCR segments that sit on the same visual row into one text line in
    /// reading order, so "CA REDEMP VA" and its price column "0.60" become a
    /// single self-contained line. Input must already be sorted top-to-bottom
    /// then left-to-right.
    public static func composedRows(from lines: [OCRLine], rowTolerance: Double = defaultRowTolerance) -> [String] {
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
