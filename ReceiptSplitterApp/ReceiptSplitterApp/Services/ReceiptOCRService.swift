import UIKit
import ReceiptSplitterCore

protocol ReceiptOCRServicing: Sendable {
    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout
}

enum OCRLayoutSorter {
    static func sorted(_ lines: [OCRLine]) -> [OCRLine] {
        // 与 OCRRowComposer 共用按竖直重叠的行分组，保证排序与拼行一致
        OCRRowComposer.groupedRows(from: lines).flatMap { $0 }
    }
}
