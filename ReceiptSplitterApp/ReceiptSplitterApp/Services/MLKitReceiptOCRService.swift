import CoreImage
import UIKit
import ReceiptSplitterCore
import MLKitVision
import MLKitTextRecognition

struct OCRPixelSize: Hashable, Sendable {
    let width: Int
    let height: Int

    var longEdge: Int { max(width, height) }
    var shortEdge: Int { min(width, height) }
    var pixelCount: Int64 {
        let (count, overflow) = Int64(width).multipliedReportingOverflow(by: Int64(height))
        // Clamp malformed externally constructed sizes for diagnostics rather than trapping.
        return overflow ? Int64.max : count
    }

    func oriented(longEdge: Int, shortEdge: Int) -> OCRPixelSize {
        width >= height
            ? OCRPixelSize(width: longEdge, height: shortEdge)
            : OCRPixelSize(width: shortEdge, height: longEdge)
    }
}

enum OCRRecognitionScaleRole: String, Equatable, Sendable {
    case primary
    case repairLow = "repair-low"
    case repairHigh = "repair-high"
}

struct OCRRecognitionScaleDecision: Equatable, Sendable {
    let role: OCRRecognitionScaleRole
    let nominalLongEdge: Int
    let minimumShortEdge: Int
    let targetSize: OCRPixelSize
    let wasPixelCapped: Bool
    let meetsMinimumShortEdge: Bool
    let shouldResample: Bool
    let allowsOriginalFallback: Bool
}

struct OCRRecognitionScalePlan: Equatable, Sendable {
    let sourceSize: OCRPixelSize
    let isAdaptive: Bool
    let decisions: [OCRRecognitionScaleDecision]
    let uniqueTargets: [OCRRecognitionScaleDecision]

    var primary: OCRRecognitionScaleDecision { uniqueTargets[0] }
    var alternates: [OCRRecognitionScaleDecision] { Array(uniqueTargets.dropFirst()) }

    var diagnosticNote: String {
        let target = primary.targetSize
        let cappedRoles = decisions.filter(\.wasPixelCapped).map(\.role.rawValue)
        let shortfallRoles = decisions
            .filter { isAdaptive && !$0.meetsMinimumShortEdge }
            .map(\.role.rawValue)
        var note = "OCR尺度 primary=\(target.width)×\(target.height)，自适应=\(isAdaptive ? "是" : "否")，8MP上限=\(cappedRoles.isEmpty ? "无" : cappedRoles.joined(separator: "+"))，唯一尺度=\(uniqueTargets.count)/\(decisions.count)"
        if !shortfallRoles.isEmpty {
            note += "，未达最低短边=\(shortfallRoles.joined(separator: "+"))"
        }
        return note
    }
}

enum OCRRecognitionScalePlanningError: Error, Equatable, Sendable {
    case invalidSourceSize(width: Int, height: Int)
}

enum OCRRecognitionScalePlanner {
    private static let hardPixelCap: Int64 = 8_000_000
    private static let resamplingTolerance = 0.02
    private static let policies: [(role: OCRRecognitionScaleRole, nominalLongEdge: Int, minimumShortEdge: Int)] = [
        (.primary, 3_000, 1_200),
        (.repairLow, 2_500, 1_000),
        (.repairHigh, 3_500, 1_400)
    ]

    static func plan(sourceWidth: Int, sourceHeight: Int) throws -> OCRRecognitionScalePlan {
        guard sourceWidth > 0, sourceHeight > 0 else {
            throw OCRRecognitionScalePlanningError.invalidSourceSize(width: sourceWidth, height: sourceHeight)
        }
        let (_, sourcePixelCountOverflow) = Int64(sourceWidth)
            .multipliedReportingOverflow(by: Int64(sourceHeight))
        guard !sourcePixelCountOverflow else {
            throw OCRRecognitionScalePlanningError.invalidSourceSize(width: sourceWidth, height: sourceHeight)
        }

        let source = OCRPixelSize(width: sourceWidth, height: sourceHeight)
        let longEdgeQuotient = source.longEdge / 3
        let longEdgeRemainder = source.longEdge % 3
        let isAdaptive = source.shortEdge < longEdgeQuotient
            || (source.shortEdge == longEdgeQuotient && longEdgeRemainder > 0)
        let decisions = policies.map { policy in
            makeDecision(policy: policy, source: source, isAdaptive: isAdaptive)
        }
        var seenSizes = Set<OCRPixelSize>()
        let uniqueTargets = decisions.filter { seenSizes.insert($0.targetSize).inserted }

        return OCRRecognitionScalePlan(
            sourceSize: source,
            isAdaptive: isAdaptive,
            decisions: decisions,
            uniqueTargets: uniqueTargets
        )
    }

    private static func makeDecision(
        policy: (role: OCRRecognitionScaleRole, nominalLongEdge: Int, minimumShortEdge: Int),
        source: OCRPixelSize,
        isAdaptive: Bool
    ) -> OCRRecognitionScaleDecision {
        let nominalFactor = Double(policy.nominalLongEdge) / Double(source.longEdge)
        guard isAdaptive else {
            let shouldResample = abs(nominalFactor - 1) > resamplingTolerance
            let targetSize: OCRPixelSize
            if shouldResample {
                let targetShort = Int(ceil(nominalFactor * Double(source.shortEdge)))
                targetSize = source.oriented(longEdge: policy.nominalLongEdge, shortEdge: targetShort)
            } else {
                targetSize = source
            }
            return OCRRecognitionScaleDecision(
                role: policy.role,
                nominalLongEdge: policy.nominalLongEdge,
                minimumShortEdge: policy.minimumShortEdge,
                targetSize: targetSize,
                wasPixelCapped: false,
                meetsMinimumShortEdge: true,
                shouldResample: shouldResample,
                allowsOriginalFallback: policy.role == .primary
            )
        }

        let minimumShortFactor = Double(policy.minimumShortEdge) / Double(source.shortEdge)
        let requiredFactor = max(nominalFactor, minimumShortFactor)
        let pixelCapFactor = sqrt(Double(hardPixelCap) / Double(source.pixelCount))
        let wasPixelCapped = pixelCapFactor < requiredFactor
        let factor = min(requiredFactor, pixelCapFactor)
        let shouldResample = wasPixelCapped || abs(factor - 1) > resamplingTolerance
        let targetSize: OCRPixelSize

        if !shouldResample {
            targetSize = source
        } else if wasPixelCapped {
            var targetLong = max(1, Int((factor * Double(source.longEdge)).rounded(.down)))
            let targetShort = max(1, Int((factor * Double(source.shortEdge)).rounded(.down)))
            let maximumTargetLong = max(1, Int(hardPixelCap / Int64(targetShort)))
            targetLong = min(targetLong, maximumTargetLong)
            targetSize = source.oriented(longEdge: targetLong, shortEdge: targetShort)
        } else if minimumShortFactor >= nominalFactor {
            let targetLong = Int((factor * Double(source.longEdge)).rounded(.down))
            targetSize = source.oriented(longEdge: targetLong, shortEdge: policy.minimumShortEdge)
        } else {
            let targetShort = Int((factor * Double(source.shortEdge)).rounded(.down))
            targetSize = source.oriented(longEdge: policy.nominalLongEdge, shortEdge: targetShort)
        }

        return OCRRecognitionScaleDecision(
            role: policy.role,
            nominalLongEdge: policy.nominalLongEdge,
            minimumShortEdge: policy.minimumShortEdge,
            targetSize: targetSize,
            wasPixelCapped: wasPixelCapped,
            meetsMinimumShortEdge: targetSize.shortEdge >= policy.minimumShortEdge,
            shouldResample: shouldResample,
            allowsOriginalFallback: false
        )
    }
}

/// On-device OCR via Google ML Kit. A second engine alongside Apple Vision:
/// Vision drops thin thermal digits on faint receipts (e.g. the "6" of 6.99),
/// which ML Kit / PP-OCR-class engines read correctly. Uses the Chinese script
/// recognizer because it also covers Latin, so one engine handles both the
/// English and the Chinese receipts this app sees.
///
/// Emits the same normalized geometry as `VisionReceiptOCRService` (0..1,
/// bottom-left origin, y = bottom edge) so the existing OCRRowComposer pipeline
/// is unchanged.
final class MLKitReceiptOCRService: ReceiptOCRServicing {
    private static let ciContext = CIContext()

    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout {
        guard let cgImage = image.cgImage else { return OCRLayout(lines: []) }

        // Bake the EXIF orientation into pixels (a 90°-multiple rotation, lossless)
        // so ML Kit frames come back in an upright pixel space we can normalize
        // directly — no perspective warp, which is what hurt Vision.
        let upright = Self.uprightCGImage(cgImage, orientation: image.imageOrientation)
        let uprightImage = UIImage(cgImage: upright)
        let visionImage = VisionImage(image: uprightImage)
        visionImage.orientation = .up

        let width = CGFloat(upright.width)
        let height = CGFloat(upright.height)
        // Latin recognizer (TextRecognizerOptions): these US receipts print item
        // names in English + numeric prices, exactly what Vision was dropping.
        // Must pass options — the no-arg textRecognizer() factory doesn't exist in
        // this version. Avoids the Chinese model-bundle path issue in the SPM
        // wrapper. (Switch to ChineseTextRecognizerOptions() once that resource is
        // resolved, for receipts that print actual Chinese characters.)
        let recognizer = TextRecognizer.textRecognizer(options: TextRecognizerOptions())

        let lines: [OCRLine] = try await withCheckedThrowingContinuation { continuation in
            recognizer.process(visionImage) { result, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let result, width > 0, height > 0 else {
                    continuation.resume(returning: [])
                    return
                }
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
                                // ML Kit is top-left origin; flip to bottom-left, y = bottom edge.
                                y: Double((height - frame.maxY) / height),
                                width: Double(frame.width / width),
                                height: Double(frame.height / height),
                                slope: Self.baselineSlope(
                                    of: element,
                                    imageWidth: width,
                                    imageHeight: height
                                )
                            ))
                        }
                    }
                }
                continuation.resume(returning: out)
            }
        }

        return OCRLayout(lines: OCRLayoutSorter.sorted(lines))
    }

    /// 从词框的四个角点算基线斜率（归一化坐标，左下原点）。
    ///
    /// `element.frame` 只是轴对齐外接矩形，把每个词的倾斜信息全丢了；而斜着的词，
    /// 外接矩形比字本身高出 `词宽 × |斜率|`，同行判定拿这个虚高算重叠就会把相邻行
    /// 判成一行。角点在 `MLKTextElement.cornerPoints`，顺时针从左上开始。
    private static func baselineSlope(
        of element: TextElement,
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> Double {
        let points = element.cornerPoints.map(\.cgPointValue)
        guard points.count == 4, imageWidth > 0, imageHeight > 0 else { return 0 }
        // 顺时针 [左上, 右上, 右下, 左下]，取底边。
        let bottomLeft = points[3]
        let bottomRight = points[2]
        let dx = Double((bottomRight.x - bottomLeft.x) / imageWidth)
        guard abs(dx) > 1e-6 else { return 0 }
        // ML Kit 是左上原点，翻成左下原点后 y 方向取反。
        let dy = Double((bottomLeft.y - bottomRight.y) / imageHeight)
        let slope = dy / dx
        // 离谱的斜率一定是角点错了（例如竖排或识别噪声），当没有。
        return abs(slope) < 1 ? slope : 0
    }

    private static func uprightCGImage(_ cgImage: CGImage, orientation: UIImage.Orientation) -> CGImage {
        guard orientation != .up else { return cgImage }
        let oriented = CIImage(cgImage: cgImage).oriented(orientation.cgImagePropertyOrientation)
        return ciContext.createCGImage(oriented, from: oriented.extent) ?? cgImage
    }
}
