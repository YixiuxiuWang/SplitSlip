import CoreImage
import ImageIO
import UIKit
import Vision
import ReceiptSplitterCore

final class VisionReceiptOCRService: ReceiptOCRServicing {
    private static let ciContext = CIContext()

    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout {
        guard let cgImage = image.cgImage else { return OCRLayout(lines: []) }
        // Bake the photo's orientation into pixels first, then deskew/dewarp the
        // receipt so its rows are horizontal. On a tilted or curled receipt the
        // price column otherwise loses vertical overlap with its item name and
        // gets stitched onto the wrong line ("串行"). Both steps fall back to the
        // previous image if they can't improve it, so a flat receipt is unharmed.
        let upright = Self.uprightImage(cgImage, orientation: image.imageOrientation.cgImagePropertyOrientation)
        let rectified = Self.rectifiedDocument(in: upright) ?? upright
        let lines = try Self.recognizeLines(in: rectified)
        return OCRLayout(lines: OCRLayoutSorter.sorted(lines))
    }

    private static func recognizeLines(in cgImage: CGImage) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US", "zh-Hans"]
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation -> OCRLine? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = observation.boundingBox
            return OCRLine(text: text, x: box.minX, y: box.minY, width: box.width, height: box.height)
        }
    }

    /// Renders the image with its EXIF orientation applied so everything
    /// downstream can assume an upright `.up` image.
    private static func uprightImage(_ cgImage: CGImage, orientation: CGImagePropertyOrientation) -> CGImage {
        guard orientation != .up else { return cgImage }
        let oriented = CIImage(cgImage: cgImage).oriented(orientation)
        return ciContext.createCGImage(oriented, from: oriented.extent) ?? cgImage
    }

    /// Detects the receipt's quadrilateral and perspective-corrects it to a flat
    /// rectangle. Returns nil (caller keeps the original) when no confident
    /// document is found.
    private static func rectifiedDocument(in cgImage: CGImage) -> CGImage? {
        let request = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first,
              observation.confidence >= 0.5 else { return nil }

        let ciImage = CIImage(cgImage: cgImage)
        let width = ciImage.extent.width
        let height = ciImage.extent.height
        func point(_ normalized: CGPoint) -> CIVector {
            CIVector(x: normalized.x * width, y: normalized.y * height)
        }

        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(point(observation.topLeft), forKey: "inputTopLeft")
        filter.setValue(point(observation.topRight), forKey: "inputTopRight")
        filter.setValue(point(observation.bottomLeft), forKey: "inputBottomLeft")
        filter.setValue(point(observation.bottomRight), forKey: "inputBottomRight")

        guard let output = filter.outputImage,
              output.extent.width > 1, output.extent.height > 1 else { return nil }
        return ciContext.createCGImage(output, from: output.extent)
    }
}

extension UIImage.Orientation {
    var cgImagePropertyOrientation: CGImagePropertyOrientation {
        switch self {
        case .up:
            return .up
        case .upMirrored:
            return .upMirrored
        case .down:
            return .down
        case .downMirrored:
            return .downMirrored
        case .left:
            return .left
        case .leftMirrored:
            return .leftMirrored
        case .right:
            return .right
        case .rightMirrored:
            return .rightMirrored
        @unknown default:
            return .up
        }
    }
}
