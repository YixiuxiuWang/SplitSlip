import UIKit
import ReceiptSplitterCore

protocol ReceiptOCRServicing {
    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout
}

enum OCRLayoutSorter {
    static func sorted(_ lines: [OCRLine]) -> [OCRLine] {
        lines.sorted { lhs, rhs in
            if abs(lhs.y - rhs.y) > 0.02 { return lhs.y > rhs.y }
            return lhs.x < rhs.x
        }
    }
}
