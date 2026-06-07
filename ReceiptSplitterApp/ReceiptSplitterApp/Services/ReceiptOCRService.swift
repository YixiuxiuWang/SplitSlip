import UIKit
import ReceiptSplitterCore

protocol ReceiptOCRServicing: Sendable {
    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout
}

enum OCRLayoutSorter {
    private static let rowTolerance = 0.02

    static func sorted(_ lines: [OCRLine]) -> [OCRLine] {
        struct IndexedLine {
            let line: OCRLine
            let originalIndex: Int
        }

        struct RowedLine {
            let line: OCRLine
            let rowIndex: Int
            let originalIndex: Int
        }

        let yOrderedLines = lines.enumerated()
            .map { IndexedLine(line: $0.element, originalIndex: $0.offset) }
            .sorted { lhs, rhs in
                if lhs.line.y != rhs.line.y { return lhs.line.y > rhs.line.y }
                if lhs.line.x != rhs.line.x { return lhs.line.x < rhs.line.x }
                return lhs.originalIndex < rhs.originalIndex
            }

        var rowAnchors: [Double] = []
        var rowedLines: [RowedLine] = []
        for indexedLine in yOrderedLines {
            if let rowIndex = rowAnchors.indices.last,
               abs(indexedLine.line.y - rowAnchors[rowIndex]) <= rowTolerance {
                rowedLines.append(RowedLine(line: indexedLine.line, rowIndex: rowIndex, originalIndex: indexedLine.originalIndex))
            } else {
                rowAnchors.append(indexedLine.line.y)
                rowedLines.append(RowedLine(line: indexedLine.line, rowIndex: rowAnchors.count - 1, originalIndex: indexedLine.originalIndex))
            }
        }

        return rowedLines.sorted { lhs, rhs in
            if lhs.rowIndex != rhs.rowIndex { return lhs.rowIndex < rhs.rowIndex }
            if lhs.line.x != rhs.line.x { return lhs.line.x < rhs.line.x }
            return lhs.originalIndex < rhs.originalIndex
        }
        .map(\.line)
    }
}
