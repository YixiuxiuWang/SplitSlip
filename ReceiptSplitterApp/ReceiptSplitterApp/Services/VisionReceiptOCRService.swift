import UIKit
import Vision
import ReceiptSplitterCore

final class VisionReceiptOCRService: ReceiptOCRServicing {
    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout {
        guard let cgImage = image.cgImage else { return OCRLayout(lines: []) }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US", "zh-Hans"]
        let handler = VNImageRequestHandler(cgImage: cgImage)
        try handler.perform([request])
        let observations = request.results ?? []
        let lines = observations.compactMap { observation -> OCRLine? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = observation.boundingBox
            return OCRLine(text: text, x: box.minX, y: box.minY, width: box.width, height: box.height)
        }
        return OCRLayout(lines: OCRLayoutSorter.sorted(lines))
    }
}
