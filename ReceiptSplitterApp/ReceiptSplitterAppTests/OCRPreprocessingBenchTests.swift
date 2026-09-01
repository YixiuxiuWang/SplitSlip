import XCTest
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
@testable import ReceiptSplitterApp
import ReceiptSplitterCore
import MLKitVision
import MLKitTextRecognition

/// Dev-only 对照实验台：对同一张淡墨小票跑多组图像预处理变体，用真实 ML Kit
/// 识别，按"读对了几个票面金额"打分。
///
/// 默认跳过（`BENCH_IMAGE` 未设时直接 return），所以它不会拖慢日常测试。跑法：
///   BENCH_IMAGE=/path/img4.jpg BENCH_OUT=/path/out xcodebuild ... test \
///     -only-testing:ReceiptSplitterAppTests/OCRPreprocessingBenchTests
final class OCRPreprocessingBenchTests: XCTestCase {
    /// 票面真值：9 个商品金额 + 汇总。评分 = 命中几个（按多重集，重复值要各算一次）。
    private static let groundTruthAmounts = [
        "3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49",
        "26.30", "26.30", "26.30", "0.00",
    ]
    /// 只有这两个是当前读错的，单独盯住。
    private static let targetAmounts = ["6.99", "3.59"]

    func testPreprocessingVariantBench() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let imageList = environment["BENCH_IMAGE"] else {
            throw XCTSkip("未设 BENCH_IMAGE，跳过对照实验")
        }
        // 逗号分隔可以一次跑多张图（输入尺寸扫描用）。
        let imagePaths = imageList.split(separator: ",").map(String.init)
        let selected = environment["BENCH_VARIANTS"]?.split(separator: ",").map(String.init)
        var fullReport = ""
        for imagePath in imagePaths {
            fullReport += try await runBench(imagePath: imagePath, onlyVariants: selected)
        }
        print(fullReport)
    }

    /// 多尺度集成实验：同一张图跑几个缩放，**用小票自己印的 SUBTOTAL/TOTAL 当裁判**
    /// 挑出哪一次的识别结果自洽（商品金额之和 == 印刷总额）。
    ///
    /// 动机：R3 证明没有任何单一缩放能跨输入尺寸稳定读对这两个边界字形。但"读错"
    /// 几乎必然破坏合计等式，而"读对"必然满足它——小票自带一个零成本、零误判的
    /// 校验和。这个裁判是纯本地的，不花 LLM 调用。
    func testMultiScaleReconciliationEnsemble() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let imageList = environment["BENCH_IMAGE"] else {
            throw XCTSkip("未设 BENCH_IMAGE，跳过对照实验")
        }
        let ensemble = ["baseline", "long3000", "upscale2x", "long3500"]
        var report = "\n# 多尺度 + 合计裁判\n\n"

        for imagePath in imageList.split(separator: ",").map(String.init) {
            guard let data = FileManager.default.contents(atPath: imagePath),
                  let image = UIImage(data: data) else { continue }
            report += "\n## \(URL(fileURLWithPath: imagePath).lastPathComponent) \(Int(image.size.width))x\(Int(image.size.height))\n\n"
            report += "| 变体 | 商品和 | 印刷总额 | 自洽 | 9金额全对 |\n|---|---|---|---|---|\n"

            var winner: (name: String, allCorrect: Bool)?
            for name in ensemble {
                guard let variant = Self.variants.first(where: { $0.name == name }),
                      let processed = variant.transform(image) else { continue }
                let lines = try await Self.recognizeLines(in: processed)
                let tally = Self.tally(lines: lines)
                let tokens = lines.map(\.text)
                let allCorrect = Self.score(tokens: tokens) >= 9 && Self.targetAmounts.allSatisfy { tokens.contains($0) }
                let reconciled = tally.printedTotal.map { abs(tally.itemSum - $0) <= 2 } ?? false
                report += "| \(name) | \(tally.itemSum) | \(tally.printedTotal.map(String.init) ?? "—") | \(reconciled ? "✓" : "✗") | \(allCorrect ? "✓" : "✗") |\n"
                if reconciled, winner == nil { winner = (name, allCorrect) }
            }
            switch winner {
            case let .some(pick):
                report += "\n**裁判选中 `\(pick.name)`；该结果 9 个金额\(pick.allCorrect ? "全对 ✅" : "并非全对 ❌")**\n"
            case .none:
                report += "\n**没有变体自洽 —— 退回默认变体 + 现有标红流程**\n"
            }
        }
        print(report)
    }

    /// 多尺度 **token 级择优合并**（不是全局校验和裁判）。
    ///
    /// 依据 R3/R4 数据里的一条规律：**读错的形态是畸形的**（`59` 缺小数点、
    /// `E,99` 混进字母），**读对的形态是规范的 `d.dd`**；而且每个输入尺寸下都
    /// 至少有一个缩放把边界字形读对了。于是不必挑"哪一次整体最好"，只需按行
    /// 把各尺度的价格 token 摆在一起，取规范形态的那个。
    ///
    /// 安全性：只在**恰好一个不同的规范值**时采纳；两个尺度给出不同的规范值
    /// （比如 3.59 vs 8.59）就判冲突、交给标红，绝不替用户选一个。
    /// 各变体都是同一张图的等比缩放，归一化坐标可直接跨变体对齐。
    func testMultiScaleWellFormedMerge() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let imageList = environment["BENCH_IMAGE"] else {
            throw XCTSkip("未设 BENCH_IMAGE，跳过对照实验")
        }
        let ensemble = ["long3000", "upscale2x", "long3500"]
        var report = "\n# 多尺度 token 级择优合并\n\n"

        for imagePath in imageList.split(separator: ",").map(String.init) {
            guard let data = FileManager.default.contents(atPath: imagePath),
                  let image = UIImage(data: data) else { continue }

            var perVariantTokens: [[OCRLine]] = []
            for name in ensemble {
                guard let variant = Self.variants.first(where: { $0.name == name }),
                      let processed = variant.transform(image) else { continue }
                let lines = try await Self.recognizeLines(in: processed)
                perVariantTokens.append(lines.filter { $0.x > 0.5 })
            }

            let merged = Self.mergeWellFormed(perVariantTokens)
            let recovered = merged.accepted.sorted { $0.y > $1.y }.map(\.value)
            let expected = ["3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49"]
            let itemsOnly = recovered.prefix(expected.count)
            let allCorrect = Array(itemsOnly) == expected

            report += "\n## \(URL(fileURLWithPath: imagePath).lastPathComponent) \(Int(image.size.width))x\(Int(image.size.height))\n"
            report += "合并结果：\(recovered.joined(separator: " "))\n"
            report += "冲突行数：\(merged.conflicts)\n"
            report += "**前 9 项 == 票面真值：\(allCorrect ? "✓ 全对" : "✗")**\n"
        }
        print(report)
    }

    /// 按归一化 y 把各尺度的价格 token 分组，每组取唯一的规范形态值。
    private static func mergeWellFormed(
        _ perVariant: [[OCRLine]]
    ) -> (accepted: [(y: Double, value: String)], conflicts: Int) {
        struct Group {
            var y: Double
            var values: Set<String>
        }
        var groups: [Group] = []
        for lines in perVariant {
            for line in lines {
                guard let minor = decimalAmountMinor(line.text) else { continue }
                let canonical = String(format: "%d.%02d", minor / 100, minor % 100)
                if let index = groups.firstIndex(where: { abs($0.y - line.y) < 0.008 }) {
                    groups[index].values.insert(canonical)
                } else {
                    groups.append(Group(y: line.y, values: [canonical]))
                }
            }
        }
        var accepted: [(y: Double, value: String)] = []
        var conflicts = 0
        for group in groups {
            if group.values.count == 1, let only = group.values.first {
                accepted.append((group.y, only))
            } else {
                conflicts += 1
            }
        }
        return (accepted, conflicts)
    }

    /// 本地裁判：几何 + 强制两位小数。
    ///
    /// 关键点是**只认 `d.dd` 形态且落在价格列（x > 0.5）的 token**：表头的电话
    /// 号码、日期、门店号都是无小数点的整数串，这一条就把它们全挡在外面（我第一版
    /// 用"行尾数字"做裁判，被 `307-0062` 之类污染，商品和算出 191.36 这种废数）。
    /// 商品 = 价格列里位于 SUBTOTAL 行之上的金额；印刷总额 = SUBTOTAL 行的金额。
    private static func tally(lines: [OCRLine]) -> (itemSum: Int, printedTotal: Int?) {
        let summaryY = lines
            .filter { ["SUBTOTAL", "TOTAL"].contains(where: $0.text.uppercased().contains) }
            .map(\.y)
            .max()
        guard let summaryY else { return (0, nil) }

        var itemSum = 0
        var printedTotal: Int?
        for line in lines {
            guard line.x > 0.5, let amount = decimalAmountMinor(line.text) else { continue }
            if line.y > summaryY {
                itemSum += amount
            } else if printedTotal == nil, abs(line.y - summaryY) < 0.01 {
                printedTotal = amount
            }
        }
        return (itemSum, printedTotal)
    }

    /// 只接受 `d.dd` / `d,dd`（逗号是热敏票上小数点的常见误识）。
    private static func decimalAmountMinor(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let match = trimmed.range(of: #"^\d{1,3}[.,]\d{2}$"#, options: .regularExpression),
              match.lowerBound == trimmed.startIndex else { return nil }
        let parts = trimmed.split(whereSeparator: { $0 == "." || $0 == "," })
        guard parts.count == 2, let whole = Int(parts[0]), let fraction = Int(parts[1]) else { return nil }
        return whole * 100 + fraction
    }

    static func recognizeLinesPublic(in image: UIImage) async throws -> [OCRLine] { try await recognizeLines(in: image) }

    private static func recognizeLines(in image: UIImage) async throws -> [OCRLine] {
        let visionImage = VisionImage(image: image)
        visionImage.orientation = .up
        let recognizer = TextRecognizer.textRecognizer(options: TextRecognizerOptions())
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        return try await withCheckedThrowingContinuation { continuation in
            recognizer.process(visionImage) { result, error in
                if let error { continuation.resume(throwing: error); return }
                guard let result, width > 0, height > 0 else { continuation.resume(returning: []); return }
                var out: [OCRLine] = []
                for block in result.blocks {
                    for line in block.lines {
                        for element in line.elements {
                            let text = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !text.isEmpty else { continue }
                            let frame = element.frame
                            out.append(OCRLine(
                                text: text,
                                x: Double(frame.minX / width),
                                y: Double((height - frame.maxY) / height),
                                width: Double(frame.width / width),
                                height: Double(frame.height / height)
                            ))
                        }
                    }
                }
                continuation.resume(returning: out)
            }
        }
    }

    private func runBench(imagePath: String, onlyVariants: [String]?) async throws -> String {
        guard let data = FileManager.default.contents(atPath: imagePath),
              let image = UIImage(data: data) else {
            XCTFail("读不到实验图片：\(imagePath)")
            return ""
        }

        var report = "# OCR 预处理变体对照\n\n源图：\(imagePath) \(Int(image.size.width))x\(Int(image.size.height))\n\n"
        var rows: [(name: String, score: Int, targets: String, elapsed: Double, tokens: [String])] = []

        let variants = onlyVariants.map { names in
            Self.variants.filter { names.contains($0.name) }
        } ?? Self.variants

        for variant in variants {
            guard let processed = variant.transform(image) else {
                rows.append((variant.name, -1, "变换失败", 0, []))
                continue
            }
            let started = Date()
            let tokens = try await Self.recognizeTokens(in: processed)
            let elapsed = Date().timeIntervalSince(started)
            let score = Self.score(tokens: tokens)
            let targets = Self.targetAmounts
                .map { "\($0)=\(tokens.contains($0) ? "✓" : "✗")" }
                .joined(separator: " ")
            rows.append((variant.name, score, targets, elapsed, tokens))
        }

        report += "| 变体 | 命中/\(Self.groundTruthAmounts.count) | 6.99 & 3.59 | 耗时(s) |\n|---|---|---|---|\n"
        for row in rows.sorted(by: { $0.score > $1.score }) {
            report += "| \(row.name) | \(row.score) | \(row.targets) | \(String(format: "%.2f", row.elapsed)) |\n"
        }
        report += "\n## 各变体识别到的价格列 token\n\n"
        for row in rows {
            let amountish = row.tokens.filter { $0.range(of: #"^[\d.,]+$"#, options: .regularExpression) != nil }
            report += "### \(row.name) (score \(row.score))\n\(amountish.joined(separator: " "))\n\n"
        }

        return report
    }

    // MARK: - 变体定义

    private struct Variant: @unchecked Sendable {
        let name: String
        let transform: @Sendable (UIImage) -> UIImage?
    }

    private nonisolated(unsafe) static let variants: [Variant] = [
        Variant(name: "baseline") { $0 },
        Variant(name: "upscale2x") { scaled($0, by: 2) },
        Variant(name: "upscale3x") { scaled($0, by: 3) },
        Variant(name: "upscale4x") { scaled($0, by: 4) },
        Variant(name: "contrast") { contrastBoosted($0) },
        Variant(name: "flatfield") { flatFielded($0) },
        Variant(name: "unsharp") { unsharpMasked($0) },
        Variant(name: "crop") { croppedToReceipt($0) },
        Variant(name: "crop+2x") { croppedToReceipt($0).flatMap { scaled($0, by: 2) } },
        Variant(name: "crop+3x") { croppedToReceipt($0).flatMap { scaled($0, by: 3) } },
        Variant(name: "crop+4x") { croppedToReceipt($0).flatMap { scaled($0, by: 4) } },
        Variant(name: "crop+3x+contrast") { croppedToReceipt($0).flatMap { scaled($0, by: 3) }.flatMap { contrastBoosted($0) } },
        Variant(name: "crop+3x+unsharp") { croppedToReceipt($0).flatMap { scaled($0, by: 3) }.flatMap { unsharpMasked($0) } },
        Variant(name: "crop+3x+flatfield") { croppedToReceipt($0).flatMap { scaled($0, by: 3) }.flatMap { flatFielded($0) } },
        Variant(name: "2x+contrast") { scaled($0, by: 2).flatMap { contrastBoosted($0) } },
        Variant(name: "3x+unsharp") { scaled($0, by: 3).flatMap { unsharpMasked($0) } },
        // 归一化到固定长边：与"盲目 2x"对照，看哪种规则跨输入尺寸更稳。
        Variant(name: "long2500") { normalizedLongEdge($0, to: 2500) },
        Variant(name: "long3000") { normalizedLongEdge($0, to: 3000) },
        Variant(name: "long3500") { normalizedLongEdge($0, to: 3500) },
        Variant(name: "long4000") { normalizedLongEdge($0, to: 4000) },
        Variant(name: "crop+long3000") { croppedToReceipt($0).flatMap { normalizedLongEdge($0, to: 3000) } },
        Variant(name: "crop+long4000") { croppedToReceipt($0).flatMap { normalizedLongEdge($0, to: 4000) } },
    ]

    /// 把长边缩放到指定像素数（可放大也可缩小），保持长宽比。
    static func normalizedLongEdge(_ image: UIImage, to target: CGFloat) -> UIImage? {
        let longEdge = max(image.size.width, image.size.height)
        guard longEdge > 0 else { return nil }
        return scaled(image, by: target / longEdge)
    }

    // MARK: - 图像变换

    private static let ciContext = CIContext()

    private static func render(_ ciImage: CIImage) -> UIImage? {
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    static func scaled(_ image: UIImage, by factor: CGFloat) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = input
        filter.scale = Float(factor)
        filter.aspectRatio = 1
        guard let output = filter.outputImage else { return nil }
        return render(output)
    }

    static func contrastBoosted(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)
        let controls = CIFilter.colorControls()
        controls.inputImage = input
        controls.saturation = 0
        controls.contrast = 2.2
        controls.brightness = 0.08
        guard let output = controls.outputImage else { return nil }
        return render(output)
    }

    /// 平场校正：除以局部背景亮度，把纸面明暗不匀压平，再拉伸对比度。
    /// 这是肉眼实验里让 KONJAK 那行 3.59 从残影变清晰的那一套。
    static func flatFielded(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)
        let mono = CIFilter.photoEffectMono()
        mono.inputImage = input
        guard let gray = mono.outputImage else { return nil }

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = gray
        blur.radius = 25
        guard let background = blur.outputImage?.cropped(to: gray.extent) else { return nil }

        let divide = CIFilter.divideBlendMode()
        divide.inputImage = gray
        divide.backgroundImage = background
        guard let divided = divide.outputImage else { return nil }

        let controls = CIFilter.colorControls()
        controls.inputImage = divided
        controls.contrast = 1.8
        controls.brightness = -0.05
        guard let output = controls.outputImage?.cropped(to: gray.extent) else { return nil }
        return render(output)
    }

    static func unsharpMasked(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)
        let filter = CIFilter.unsharpMask()
        filter.inputImage = input
        filter.radius = 2.5
        filter.intensity = 1.5
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return render(output)
    }

    /// 裁到小票纸面：小票是画面里最亮的连通区域，按行/列亮度投影找边界。
    /// 实验阶段够用；若这条路胜出，正式实现要换成更稳的检测。
    static func croppedToReceipt(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let threshold: UInt8 = 110
        func bounds(alongRows: Bool) -> (Int, Int)? {
            let outer = alongRows ? height : width
            let inner = alongRows ? width : height
            var first: Int?
            var last: Int?
            for o in 0..<outer {
                var bright = 0
                for i in 0..<inner {
                    let value = alongRows ? pixels[o * width + i] : pixels[i * width + o]
                    if value > threshold { bright += 1 }
                }
                if bright > inner / 4 {
                    if first == nil { first = o }
                    last = o
                }
            }
            guard let f = first, let l = last, l > f else { return nil }
            return (f, l)
        }
        guard let (top, bottom) = bounds(alongRows: true),
              let (left, right) = bounds(alongRows: false) else { return nil }

        let pad = 8
        let rect = CGRect(
            x: max(0, left - pad),
            y: max(0, top - pad),
            width: min(width, right - left + 2 * pad),
            height: min(height, bottom - top + 2 * pad)
        )
        guard rect.width > 50, rect.height > 50, let cropped = cgImage.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped)
    }

    // MARK: - OCR + 评分

    private static func recognizeTokens(in image: UIImage) async throws -> [String] {
        let visionImage = VisionImage(image: image)
        visionImage.orientation = .up
        let recognizer = TextRecognizer.textRecognizer(options: TextRecognizerOptions())
        return try await withCheckedThrowingContinuation { continuation in
            recognizer.process(visionImage) { result, error in
                if let error { continuation.resume(throwing: error); return }
                guard let result else { continuation.resume(returning: []); return }
                var tokens: [String] = []
                for block in result.blocks {
                    for line in block.lines {
                        for element in line.elements {
                            let text = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !text.isEmpty { tokens.append(text) }
                        }
                    }
                }
                continuation.resume(returning: tokens)
            }
        }
    }

    /// 多重集命中数：真值里每个金额各算一次，重复值要出现同样多次才全算。
    private static func score(tokens: [String]) -> Int {
        var remaining = tokens
        var hits = 0
        for truth in groundTruthAmounts {
            if let index = remaining.firstIndex(of: truth) {
                remaining.remove(at: index)
                hits += 1
            }
        }
        return hits
    }
}

/// 端到端验证**真正会上线的** `MLKitReceiptOCRService`（含多尺度合并），
/// 而不是实验台里的变体。跑法同上，设 BENCH_IMAGE。
final class MLKitServiceEndToEndBenchTests: XCTestCase {
    func testShippedServiceReadsAllAmountsAcrossInputScales() async throws {
        guard let imageList = ProcessInfo.processInfo.environment["BENCH_IMAGE"] else {
            throw XCTSkip("未设 BENCH_IMAGE")
        }
        let expected = ["3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49"]
        let service = MLKitReceiptOCRService()
        var report = "\n# 上线配置端到端验证\n\n| 输入 | 价格列读数 | 全对 | 耗时(s) |\n|---|---|---|---|\n"

        for imagePath in imageList.split(separator: ",").map(String.init) {
            guard let data = FileManager.default.contents(atPath: imagePath),
                  let image = UIImage(data: data) else { continue }
            let started = Date()
            let layout = try await service.recognizeReceipt(in: image)
            let elapsed = Date().timeIntervalSince(started)
            let amounts = layout.lines
                .filter { $0.x > 0.5 && $0.y > 0.42 }
                .sorted { $0.y > $1.y }
                .map(\.text)
                .filter { $0.range(of: #"^\d{1,3}[.,]\d{2}$"#, options: .regularExpression) != nil }
                .map { $0.replacingOccurrences(of: ",", with: ".") }
            let allCorrect = Array(amounts.prefix(expected.count)) == expected
            report += "| \(URL(fileURLWithPath: imagePath).lastPathComponent) | \(amounts.prefix(9).joined(separator: " ")) | \(allCorrect ? "✓" : "✗") | \(String(format: "%.2f", elapsed)) |\n"
            // 下游真正吃的是 composedRows，顺带确认那两行现在带上了正确价格。
            let rows = OCRRowComposer.composedRows(from: layout.lines)
            for row in rows where row.uppercased().contains("NOODLE") || row.uppercased().contains("NO0DLE") || row.uppercased().contains("PEPPER SAUCE") {
                report += "    ↳ \(row)\n"
            }
        }
        print(report)
    }
}

/// 扫描"跑哪几个缩放"的组合，找能稳定全对又最省的那一组。
final class ScaleSetSweepBenchTests: XCTestCase {
    private static let configs: [[CGFloat]] = [
        [3000, 2500, 3500],
        [3000, 2500],
    ]

    func testScaleSetSweep() async throws {
        guard let imageList = ProcessInfo.processInfo.environment["BENCH_IMAGE"] else {
            throw XCTSkip("未设 BENCH_IMAGE")
        }
        let expected = ["3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49"]
        let paths = imageList.split(separator: ",").map(String.init)
        var report = "\n# 缩放组合扫描\n\n| 组合 | 全对/输入数 | 平均耗时(s) |\n|---|---|---|\n"

        for config in Self.configs {
            var wins = 0
            var total = 0.0
            for path in paths {
                guard let data = FileManager.default.contents(atPath: path),
                      let image = UIImage(data: data) else { continue }
                let started = Date()
                var runs: [[OCRLine]] = []
                for longEdge in config {
                    let scaled = OCRPreprocessingBenchTests.normalizedLongEdge(image, to: longEdge) ?? image
                    runs.append(try await OCRPreprocessingBenchTests.recognizeLinesPublic(in: scaled))
                }
                total += Date().timeIntervalSince(started)
                guard let base = runs.first else { continue }
                let merged = MultiScaleAmountMerger.repairingAmountTokens(
                    base: base, alternates: Array(runs.dropFirst())
                )
                let amounts = merged
                    .filter { $0.x > 0.5 && $0.y > 0.42 }
                    .sorted { $0.y > $1.y }
                    .map(\.text)
                    .filter { $0.range(of: #"^\d{1,3}[.,]\d{2}$"#, options: .regularExpression) != nil }
                    .map { $0.replacingOccurrences(of: ",", with: ".") }
                if Array(amounts.prefix(expected.count)) == expected { wins += 1 }
            }
            let label = config.map { String(Int($0)) }.joined(separator: "+")
            report += "| \(label) | \(wins)/\(paths.count) | \(String(format: "%.2f", total / Double(paths.count))) |\n"
        }
        print(report)
    }
}

/// 惰性副尺度 vs 三尺度全跑：**同一批输入上比对结果是否逐字节相同**，顺带量耗时
/// 和触发率。
///
/// 硬约束是"正确性不能降"，所以这里不满足于"两边都读对了 9 个金额"——直接比
/// `OCRLayout` 全等。相同才敢说惰性没有偷偷改变行为。跑法同上，设 BENCH_IMAGE。
final class LazyRepairScaleBenchTests: XCTestCase {
    private static let expected = ["3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49"]

    func testLazyMatchesEagerAcrossInputScales() async throws {
        guard let imageList = ProcessInfo.processInfo.environment["BENCH_IMAGE"] else {
            throw XCTSkip("未设 BENCH_IMAGE")
        }
        let lazyService = MLKitReceiptOCRService(usesLazyRepairScales: true)
        let eagerService = MLKitReceiptOCRService(usesLazyRepairScales: false)

        var report = "\n# 惰性副尺度 vs 三尺度全跑\n\n"
        report += "| 输入 | 补跑副尺度 | 判据 | 结果一致 | 9金额全对(惰性/激进) | 惰性(s) | 激进(s) | 省下 |\n"
        report += "|---|---|---|---|---|---|---|---|\n"

        var triggered = 0
        var inputs = 0
        var lazyTotal = 0.0
        var eagerTotal = 0.0
        var mismatches: [String] = []

        for imagePath in imageList.split(separator: ",").map(String.init) {
            guard let data = FileManager.default.contents(atPath: imagePath),
                  let image = UIImage(data: data) else { continue }
            inputs += 1
            let name = URL(fileURLWithPath: imagePath).lastPathComponent

            // 顺序固定：先激进再惰性，两次都是冷调用，ML Kit 的模型早在前面的用例里
            // 加载过了，不会把首次加载算进任何一边。
            let eagerStarted = Date()
            let eagerLayout = try await eagerService.recognizeReceipt(in: image)
            let eagerElapsed = Date().timeIntervalSince(eagerStarted)

            let lazyStarted = Date()
            let lazyLayout = try await lazyService.recognizeReceipt(in: image)
            let lazyElapsed = Date().timeIntervalSince(lazyStarted)

            lazyTotal += lazyElapsed
            eagerTotal += eagerElapsed

            let note = lazyService.lastDiagnostics?.note ?? ""
            let didRepair = note.contains("副尺度=补跑")
            if didRepair { triggered += 1 }
            let reasons = note.range(of: #"副尺度=补跑（([^）]*)）"#, options: .regularExpression)
                .map { String(note[$0]).replacingOccurrences(of: "副尺度=补跑（", with: "").replacingOccurrences(of: "）", with: "") }
                ?? "—"

            let identical = lazyLayout.lines == eagerLayout.lines
            if !identical { mismatches.append(name) }

            let saved = eagerElapsed > 0 ? (1 - lazyElapsed / eagerElapsed) * 100 : 0
            report += "| \(name) | \(didRepair ? "是" : "否") | \(reasons) | \(identical ? "✓" : "✗") |"
            report += " \(Self.readsAllAmounts(lazyLayout) ? "✓" : "✗")/\(Self.readsAllAmounts(eagerLayout) ? "✓" : "✗") |"
            report += " \(String(format: "%.2f", lazyElapsed)) | \(String(format: "%.2f", eagerElapsed)) |"
            report += " \(String(format: "%.0f%%", saved)) |\n"

            if !identical {
                report += "    ↳ 惰性: \(Self.amounts(lazyLayout).joined(separator: " "))\n"
                report += "    ↳ 激进: \(Self.amounts(eagerLayout).joined(separator: " "))\n"
            }
        }

        if inputs > 0 {
            report += "\n**触发率 \(triggered)/\(inputs)；平均耗时 惰性 "
            report += "\(String(format: "%.2f", lazyTotal / Double(inputs)))s vs 激进 "
            report += "\(String(format: "%.2f", eagerTotal / Double(inputs)))s**\n"
        }
        print(report)

        XCTAssertTrue(mismatches.isEmpty, "惰性与激进结果不一致：\(mismatches.joined(separator: ", "))")
    }

    /// 三个尺度分别读到了什么，以及合并器到底动了哪一手（修补 vs 补入）。
    /// 用来回答"insert 分支在这些输入上究竟有没有真的触发过"。
    func testMergerBranchBreakdown() async throws {
        guard let imageList = ProcessInfo.processInfo.environment["BENCH_IMAGE"] else {
            throw XCTSkip("未设 BENCH_IMAGE")
        }
        var report = "\n# 合并器分支拆解（主 3000 / 副 2500+3500）\n\n"
        report += "| 输入 | 主尺度畸形 token | 判据 | 修补 | 补入 | 主(s) | 副低(s) | 副高(s) | 跳过可省 |\n"
        report += "|---|---|---|---|---|---|---|---|---|\n"

        for imagePath in imageList.split(separator: ",").map(String.init) {
            guard let data = FileManager.default.contents(atPath: imagePath),
                  let image = UIImage(data: data) else { continue }
            var runs: [[OCRLine]] = []
            // 单独计每个尺度的时间。判据一旦命中，惰性和激进跑的活是一样的，端到端
            // 耗时自然也一样——「跳过能省多少」只能这样量：副尺度那两次占三次的多少。
            var elapsedByScale: [Double] = []
            for longEdge in [3000, 2500, 3500] as [CGFloat] {
                let scaled = OCRPreprocessingBenchTests.normalizedLongEdge(image, to: longEdge) ?? image
                let started = Date()
                runs.append(try await OCRPreprocessingBenchTests.recognizeLinesPublic(in: scaled))
                elapsedByScale.append(Date().timeIntervalSince(started))
            }
            guard let base = runs.first else { continue }
            let merged = MultiScaleAmountMerger.repairingAmountTokens(base: base, alternates: Array(runs.dropFirst()))

            let verdict = OCRRepairScaleTrigger.verdict(forBaseLines: base)
            let malformed = base
                .filter { $0.x > 0.5 && OCRRepairScaleTrigger.looksLikeAmountAttempt($0.text) && !OCRRepairScaleTrigger.isCanonicalAmount($0.text) }
                .map(\.text)
            // 补入是往尾部 append，修补是就地替换，所以数量差就是补入数。
            let inserted = merged.count - base.count
            let repaired = zip(base, merged.prefix(base.count)).filter { $0 != $1 }.count

            report += "| \(URL(fileURLWithPath: imagePath).lastPathComponent) |"
            report += " \(malformed.isEmpty ? "—" : malformed.joined(separator: " ")) |"
            report += " \(verdict.reasons.map(\.rawValue).joined(separator: "+").isEmpty ? "跳过" : verdict.reasons.map(\.rawValue).joined(separator: "+")) |"
            report += " \(repaired) | \(inserted) |"
            let total = elapsedByScale.reduce(0, +)
            for elapsed in elapsedByScale {
                report += " \(String(format: "%.2f", elapsed)) |"
            }
            let savable = total > 0 ? (elapsedByScale.dropFirst().reduce(0, +) / total) * 100 : 0
            report += " \(String(format: "%.0f%%", savable)) |\n"
        }
        print(report)
    }

    private static func amounts(_ layout: OCRLayout) -> [String] {
        layout.lines
            .filter { $0.x > 0.5 && $0.y > 0.42 }
            .sorted { $0.y > $1.y }
            .map(\.text)
            .filter { $0.range(of: #"^\d{1,3}[.,]\d{2}$"#, options: .regularExpression) != nil }
            .map { $0.replacingOccurrences(of: ",", with: ".") }
    }

    private static func readsAllAmounts(_ layout: OCRLayout) -> Bool {
        Array(amounts(layout).prefix(expected.count)) == expected
    }
}

/// 拿**真机导出的 OCR dump** 直接喂判据，量触发率。
///
/// 不跑 ML Kit，所以不受"这张票在哪个尺度下读成什么"影响，量的是判据本身面对真实
/// 小票的价格列会不会动不动就报。dump 格式见 App 里的「导出原始 OCR」按钮：
/// `  12 | TEXT | x=0.1 y=0.2 w=0.3 h=0.4`。
/// 跑法：`TEST_RUNNER_BENCH_OCR_DUMP=/path/a.txt,/path/b.txt`。
final class LazyRepairScaleDumpBenchTests: XCTestCase {
    func testTriggerVerdictOnRecordedOCRDumps() throws {
        guard let dumpList = ProcessInfo.processInfo.environment["BENCH_OCR_DUMP"] else {
            throw XCTSkip("未设 BENCH_OCR_DUMP")
        }
        var report = "\n# 判据在真机 OCR dump 上的表现\n\n"
        report += "| dump | 行数 | 价格列规范金额 | 判据（原样） | 判据（价格列洗干净后） | 畸形 token |\n"
        report += "|---|---|---|---|---|---|\n"

        for path in dumpList.split(separator: ",").map(String.init) {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
                report += "| \(path) | 读不出来 | — | — | — |\n"
                continue
            }
            let lines = Self.parseDump(text)
            let verdict = OCRRepairScaleTrigger.verdict(forBaseLines: lines)
            let wellFormed = lines.filter { $0.x > 0.5 && OCRRepairScaleTrigger.isCanonicalAmount($0.text) }
            let malformed = lines
                .filter { $0.x > 0.5 && OCRRepairScaleTrigger.looksLikeAmountAttempt($0.text) && !OCRRepairScaleTrigger.isCanonicalAmount($0.text) }
                .map(\.text)
            // 对照组：把**价格块之内**读坏的金额换成规范金额，模拟"同一张票、同样的
            // 版面，但价格列这次全读对了"。这是回答"干净票会不会也被判成要补跑"的唯一
            // 办法——手上没有第二张真票，就拿这张票的真实几何造一个干净版本。
            // 表头邮编、页脚件数这些价格块外的数字**故意留着不动**，正是要看它们会不会
            // 把判据顶成恒真。
            let cleaned = Self.cleaningPriceBlock(lines)
            let cleanedVerdict = OCRRepairScaleTrigger.verdict(forBaseLines: cleaned)

            report += "| \(URL(fileURLWithPath: path).lastPathComponent) | \(lines.count) | \(wellFormed.count) |"
            report += " \(verdict.reasons.isEmpty ? "跳过" : verdict.reasons.map(\.rawValue).joined(separator: "+")) |"
            report += " \(cleanedVerdict.reasons.isEmpty ? "跳过" : cleanedVerdict.reasons.map(\.rawValue).joined(separator: "+")) |"
            report += " \(malformed.isEmpty ? "—" : malformed.prefix(12).joined(separator: " ")) |\n"
        }
        print(report)
    }

    /// 把价格块（有规范金额的行围出的竖直区间）之内、价格列里读坏的 token 换成规范
    /// 金额。区间外的一概不动。
    private static func cleaningPriceBlock(_ lines: [OCRLine]) -> [OCRLine] {
        let centers = lines
            .filter { $0.x > 0.5 && OCRRepairScaleTrigger.isCanonicalAmount($0.text) }
            .map { $0.y + $0.height / 2 }
        guard let top = centers.max(), let bottom = centers.min() else { return lines }

        return lines.map { line in
            let center = line.y + line.height / 2
            guard line.x > 0.5,
                  center <= top, center >= bottom,
                  OCRRepairScaleTrigger.looksLikeAmountAttempt(line.text),
                  !OCRRepairScaleTrigger.isCanonicalAmount(line.text) else { return line }
            return OCRLine(text: "1.11", x: line.x, y: line.y, width: line.width, height: line.height, slope: line.slope)
        }
    }

    private static func parseDump(_ text: String) -> [OCRLine] {
        text.split(separator: "\n").compactMap { rawLine -> OCRLine? in
            let parts = rawLine.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 3, Int(parts[0]) != nil else { return nil }
            let geometry = parts[2]
            func value(_ key: String) -> Double? {
                guard let range = geometry.range(of: "\(key)=") else { return nil }
                let rest = geometry[range.upperBound...]
                let token = rest.prefix { !$0.isWhitespace }
                return Double(token)
            }
            guard let x = value("x"), let y = value("y"), let w = value("w"), let h = value("h") else { return nil }
            return OCRLine(text: parts[1], x: x, y: y, width: w, height: h)
        }
    }
}
