import CoreImage
import UIKit
import ReceiptSplitterCore
import MLKitVision
import MLKitTextRecognition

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
