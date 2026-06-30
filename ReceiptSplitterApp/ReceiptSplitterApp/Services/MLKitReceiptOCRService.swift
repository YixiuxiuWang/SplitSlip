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
                                height: Double(frame.height / height)
                            ))
                        }
                    }
                }
                continuation.resume(returning: out)
            }
        }

        return OCRLayout(lines: OCRLayoutSorter.sorted(lines))
    }

    private static func uprightCGImage(_ cgImage: CGImage, orientation: UIImage.Orientation) -> CGImage {
        guard orientation != .up else { return cgImage }
        let oriented = CIImage(cgImage: cgImage).oriented(orientation.cgImagePropertyOrientation)
        return ciContext.createCGImage(oriented, from: oriented.extent) ?? cgImage
    }
}
