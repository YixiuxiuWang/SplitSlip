import UIKit
import ReceiptSplitterCore

/// Debug-only data from the most recent OCR run.
/// correctedImage is the perspective-corrected, pre-scale image; actual
/// recognition sizes are recorded in note.
struct ReceiptOCRDiagnostics: Sendable {
    let didCorrectPerspective: Bool
    let correctedImage: UIImage?
    let note: String
}

final class ReceiptOCRDiagnosticsStore: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: ReceiptOCRDiagnostics?

    var snapshot: ReceiptOCRDiagnostics? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func replace(with diagnostics: ReceiptOCRDiagnostics?) {
        lock.lock()
        defer { lock.unlock() }
        stored = diagnostics
    }
}

protocol ReceiptOCRServicing: Sendable {
    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout
    var lastDiagnostics: ReceiptOCRDiagnostics? { get }
}

extension ReceiptOCRServicing {
    var lastDiagnostics: ReceiptOCRDiagnostics? { nil }
}

enum OCRLayoutSorter {
    static func sorted(_ lines: [OCRLine]) -> [OCRLine] {
        // 与 OCRRowComposer 共用按竖直重叠的行分组，保证排序与拼行一致
        OCRRowComposer.groupedRows(from: lines).flatMap { $0 }
    }
}

/// Debug-only: serializes a recognized OCR layout to a shareable text file so a
/// failing parse can be reproduced off-device. Includes the raw boxes with full
/// coordinates, the rows OCRRowComposer feeds DeepSeek, and a JSON blob of the
/// exact OCRLayout (so it can be decoded and replayed verbatim).
enum OCRLayoutDebugDump {
    static func text(for layout: OCRLayout, merchant: String) -> String {
        let sorted = OCRLayoutSorter.sorted(layout.lines)
        var out = "=== OCR DUMP ===\n"
        out += "merchant: \(merchant)\n"
        out += "raw boxes: \(layout.lines.count)\n\n"
        out += "# | text | x y w h (y = bottom edge, Vision normalized 0..1)\n"
        for (index, line) in sorted.enumerated() {
            out += String(
                format: "%3d | %@ | x=%.5f y=%.5f w=%.5f h=%.5f\n",
                index, line.text, line.x, line.y, line.width, line.height
            )
        }
        out += "\n=== COMPOSED ROWS (what DeepSeek sees) ===\n"
        for (index, row) in OCRRowComposer.composedRows(from: layout.lines).enumerated() {
            out += String(format: "%3d | %@\n", index, row)
        }
        out += "\n=== JSON (decodable OCRLayout, for replay) ===\n"
        if let data = try? JSONEncoder().encode(layout), let json = String(data: data, encoding: .utf8) {
            out += json + "\n"
        }
        return out
    }

    /// Writes the dump to a temp `.txt` and returns the file URL for sharing.
    static func writeFile(for layout: OCRLayout, merchant: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OCRDumps", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safeMerchant = merchant
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let stamp = Int(Date().timeIntervalSince1970)
        let name = "ocr-\(safeMerchant.isEmpty ? "receipt" : safeMerchant)-\(stamp).txt"
        let url = directory.appendingPathComponent(name)
        try text(for: layout, merchant: merchant).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
