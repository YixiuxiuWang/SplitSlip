import UIKit
import ReceiptSplitterCore

/// 调试用：上一次识别的几何矫正结果。为了能一眼看出"文档分割框对了没有"，
/// 导出的是**送进识别器的那张图**——分割框错了的话，这张图会明显歪掉或裁掉一块。
struct ReceiptOCRDiagnostics: Sendable {
    let didCorrectPerspective: Bool
    let correctedImage: UIImage?
    let note: String
}

/// Serializes access to diagnostics because OCR services are `Sendable` and
/// recognition may complete on a framework callback queue.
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
    /// 默认没有诊断信息，测试里的桩不用管这个。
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
    static func text(
        for layout: OCRLayout,
        merchant: String,
        parsed: ParsedReceipt? = nil,
        diagnostics: ReceiptOCRDiagnostics? = nil
    ) -> String {
        let sorted = OCRLayoutSorter.sorted(layout.lines)
        var out = "=== OCR DUMP ===\n"
        out += "merchant: \(merchant)\n"
        out += "raw boxes: \(layout.lines.count)\n"
        if let diagnostics {
            out += "几何矫正: \(diagnostics.note)\n"
        }
        out += "\n"
        out += "# | text | x y w h (y = bottom edge, Vision normalized 0..1)\n"
        for (index, line) in sorted.enumerated() {
            out += String(
                format: "%3d | %@ | x=%.5f y=%.5f w=%.5f h=%.5f\n",
                index, line.text, line.x, line.y, line.width, line.height
            )
        }
        out += geometrySelfCheck(for: layout)
        out += "\n=== COMPOSED ROWS (what DeepSeek sees) ===\n"
        for (index, row) in OCRRowComposer.composedRows(from: layout.lines).enumerated() {
            out += String(format: "%3d | %@\n", index, row)
        }
        if let parsed {
            out += "\n=== PARSED RECEIPT (post-normalize, incl. per-item tax/CRV) ===\n"
            out += "taxMinor=\(parsed.taxMinor) tipMinor=\(parsed.tipMinor) discountMinor=\(parsed.discountMinor) totalMinor=\(parsed.totalMinor)\n"
            out += "taxRateBasisPoints=\(parsed.taxRateBasisPoints.map(String.init) ?? "nil") taxableBaseMinor=\(parsed.taxableBaseMinor.map(String.init) ?? "nil")\n"
            out += "# | name | amountMinor | taxable | taxMinor | crvMinor\n"
            for (index, item) in parsed.items.enumerated() {
                out += String(
                    format: "%3d | %@ | %d | %@ | %d | %d\n",
                    index, item.name, item.amountMinor, item.isTaxable ? "T" : "F", item.taxMinor, item.crvMinor
                )
            }
            if !parsed.unassignedAmountLines.isEmpty {
                out += "unassigned: \(parsed.unassignedAmountLines.joined(separator: " | "))\n"
            }
        }

        out += "\n=== JSON (decodable OCRLayout, for replay) ===\n"
        if let data = try? JSONEncoder().encode(layout), let json = String(data: data, encoding: .utf8) {
            out += json + "\n"
        }
        return out
    }

    /// 几何自检：透视矫正到底有没有把行内倾斜压下去，这里直接给数字。
    ///
    /// 判据是"一行文字从左端走到右端，垂直漂移了几个行距"。漂移接近或超过 1 个行距时，
    /// 第 N 行的右端和第 N−1 行的左端一样高，任何按 y 的行分组都必然把相邻行搅在一起
    /// ——识别器自己的行分割也一样会崩。矫正正常的话这个数应该远小于 1。
    ///
    /// 每行的斜率用行内各词框中心做最小二乘，比只取首尾两点稳。
    ///
    /// **这个数是下界，不是真值。** 它按 `OCRRowComposer` 分好的行来量，而分组本身
    /// 就已经被倾斜带偏了——倾斜严重时一条打印行会被拆成两组、相邻两行的碎片又会被
    /// 并进同一组，量出来的漂移因此被摊薄。实测那张 99 Ranch 的票：按真实打印行
    /// 手工核对是 121% 行距，这里量出来只有 63%。所以"报警了"一定有问题，
    /// "没报警"只能说明分组后的行看着还行。
    static func geometrySelfCheck(for layout: OCRLayout) -> String {
        let rows = OCRRowComposer.groupedRows(from: layout.lines)
        let pitch = medianRowPitch(of: rows)
        var out = "\n=== 几何自检（矫正效果）===\n"
        guard pitch > 0 else { return out + "行数不足，无法判断\n" }

        var drifts: [(y: Double, slope: Double, drift: Double)] = []
        for row in rows where row.count >= 3 {
            let xs = row.map(\.x)
            guard let minX = xs.min(), let maxX = xs.max(), maxX - minX >= 0.15 else { continue }
            guard let slope = leastSquaresSlope(row) else { continue }
            let span = row.map { $0.x + $0.width }.max()! - minX
            drifts.append((row.map(\.y).reduce(0, +) / Double(row.count), slope, abs(slope) * span))
        }
        guard !drifts.isEmpty else { return out + "没有足够长的行可测\n" }

        let worst = drifts.max { $0.drift < $1.drift }!
        let median = drifts.map(\.drift).sorted()[drifts.count / 2]
        out += String(format: "行距中位数 = %.4f，可测行 %d 条\n", pitch, drifts.count)
        out += String(format: "行内漂移：中位 %.0f%% 行距，最大 %.0f%% 行距（y=%.3f，斜率 %+.4f）\n",
                      median / pitch * 100, worst.drift / pitch * 100, worst.y, worst.slope)
        out += "（按分组后的行测量，是下界；分组已被倾斜带偏，真实漂移只会更大）\n"
        out += worst.drift / pitch > 0.5
            ? "⚠️ 最大漂移超过半个行距 —— 透视没矫正干净，行分组会出错\n"
            : "✅ 漂移在半个行距以内\n"
        for entry in drifts.sorted(by: { $0.y > $1.y }) {
            out += String(format: "   y=%.3f  斜率=%+.4f  漂移=%3.0f%% 行距\n",
                          entry.y, entry.slope, entry.drift / pitch * 100)
        }
        return out
    }

    private static func leastSquaresSlope(_ row: [OCRLine]) -> Double? {
        let xs = row.map { $0.x + $0.width / 2 }
        let ys = row.map { $0.y + $0.height / 2 }
        let count = Double(xs.count)
        let meanX = xs.reduce(0, +) / count
        let meanY = ys.reduce(0, +) / count
        let denominator = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        guard denominator > 1e-9 else { return nil }
        let numerator = zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
        return numerator / denominator
    }

    private static func medianRowPitch(of rows: [[OCRLine]]) -> Double {
        let centers = rows.compactMap { row -> Double? in
            guard !row.isEmpty else { return nil }
            return row.map { $0.y + $0.height / 2 }.reduce(0, +) / Double(row.count)
        }.sorted(by: >)
        guard centers.count >= 3 else { return 0 }
        let gaps = zip(centers, centers.dropFirst()).map { $0 - $1 }.filter { $0 > 1e-6 }.sorted()
        guard !gaps.isEmpty else { return 0 }
        return gaps[gaps.count / 2]
    }

    /// 把送进识别器的那张图也写出来，和文本 dump 一起分享。分割框错了的话，
    /// 这张图会明显歪掉或裁掉一块——比对着坐标猜快得多。
    static func writeCorrectedImage(_ diagnostics: ReceiptOCRDiagnostics, merchant: String) -> URL? {
        guard let image = diagnostics.correctedImage,
              let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OCRDumps", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "ocr-\(safeName(merchant))-\(Int(Date().timeIntervalSince1970))-\(diagnostics.didCorrectPerspective ? "corrected" : "uncorrected").jpg"
        let url = directory.appendingPathComponent(name)
        return (try? data.write(to: url)) == nil ? nil : url
    }

    private static func safeName(_ merchant: String) -> String {
        let safe = merchant
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return safe.isEmpty ? "receipt" : safe
    }

    /// Writes the dump to a temp `.txt` and returns the file URL for sharing.
    static func writeFile(
        for layout: OCRLayout,
        merchant: String,
        parsed: ParsedReceipt? = nil,
        diagnostics: ReceiptOCRDiagnostics? = nil
    ) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OCRDumps", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let name = "ocr-\(safeName(merchant))-\(stamp).txt"
        let url = directory.appendingPathComponent(name)
        try text(for: layout, merchant: merchant, parsed: parsed, diagnostics: diagnostics)
            .write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
