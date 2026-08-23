import Foundation
import CoreImage
import ImageIO
import Vision
import ReceiptSplitterCore

// Mirrors VisionReceiptOCRService so the boxes we print here match what the app
// feeds OCRRowComposer on device (modulo macOS-vs-iOS Vision model versions).

let ciContext = CIContext()

func loadCGImage(_ path: String) -> (cgImage: CGImage, orientation: CGImagePropertyOrientation)? {
    let url = URL(fileURLWithPath: path)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    var orientation: CGImagePropertyOrientation = .up
    if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
       let raw = props[kCGImagePropertyOrientation] as? UInt32,
       let parsed = CGImagePropertyOrientation(rawValue: raw) {
        orientation = parsed
    }
    return (cgImage, orientation)
}

func uprightImage(_ cgImage: CGImage, orientation: CGImagePropertyOrientation) -> CGImage {
    guard orientation != .up else { return cgImage }
    let oriented = CIImage(cgImage: cgImage).oriented(orientation)
    return ciContext.createCGImage(oriented, from: oriented.extent) ?? cgImage
}

func rectifiedDocument(in cgImage: CGImage) -> CGImage? {
    let request = VNDetectDocumentSegmentationRequest()
    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
    guard (try? handler.perform([request])) != nil,
          let observation = request.results?.first,
          observation.confidence >= 0.5 else { return nil }
    let ciImage = CIImage(cgImage: cgImage)
    let width = ciImage.extent.width
    let height = ciImage.extent.height

    // Mirror of VisionReceiptOCRService.isEffectivelyFlat (+ debug print).
    func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * width, y: p.y * height) }
    let tl = px(observation.topLeft), tr = px(observation.topRight)
    let bl = px(observation.bottomLeft), br = px(observation.bottomRight)
    func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
    let topW = dist(tl, tr), botW = dist(bl, br), leftH = dist(tl, bl), rightH = dist(tr, br)
    let widthSkew = abs(topW - botW) / max(topW, botW)
    let heightSkew = abs(leftH - rightH) / max(leftH, rightH)
    let topTilt = abs(atan2(tr.y - tl.y, tr.x - tl.x) * 180 / .pi)
    let topTiltDev = min(topTilt, abs(180 - topTilt))
    let leftTilt = abs(atan2(tl.y - bl.y, tl.x - bl.x) * 180 / .pi)
    let leftTiltDev = abs(90 - leftTilt)
    let flat = widthSkew < 0.15 && heightSkew < 0.15 && topTiltDev < 8 && leftTiltDev < 8
    if ProcessInfo.processInfo.environment["OCR_DIAG_DEBUG"] != nil {
        FileHandle.standardError.write(Data(String(
            format: "[rectify] conf=%.2f widthSkew=%.3f heightSkew=%.3f topTilt=%.2f° leftTiltDev=%.2f° flat=%@\n",
            observation.confidence, widthSkew, heightSkew, topTiltDev, leftTiltDev, flat ? "YES(skip)" : "no(warp)"
        ).utf8))
    }
    if flat { return nil }

    func point(_ normalized: CGPoint) -> CIVector { CIVector(x: normalized.x * width, y: normalized.y * height) }
    guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
    filter.setValue(ciImage, forKey: kCIInputImageKey)
    filter.setValue(point(observation.topLeft), forKey: "inputTopLeft")
    filter.setValue(point(observation.topRight), forKey: "inputTopRight")
    filter.setValue(point(observation.bottomLeft), forKey: "inputBottomLeft")
    filter.setValue(point(observation.bottomRight), forKey: "inputBottomRight")
    guard let output = filter.outputImage, output.extent.width > 1, output.extent.height > 1 else { return nil }
    return ciContext.createCGImage(output, from: output.extent)
}

// Mirror of VisionReceiptOCRService.enhancedForOCR — keep in sync.
func enhancedForOCR(_ cgImage: CGImage) -> CGImage {
    var ciImage = CIImage(cgImage: cgImage)
    let targetWidth: CGFloat = 2400
    if ciImage.extent.width > 1, ciImage.extent.width < targetWidth,
       let filter = CIFilter(name: "CILanczosScaleTransform") {
        let scale = min(2.5, targetWidth / ciImage.extent.width)
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(scale, forKey: kCIInputScaleKey)
        filter.setValue(1.0, forKey: kCIInputAspectRatioKey)
        if let output = filter.outputImage { ciImage = output }
    }
    if let filter = CIFilter(name: "CIColorControls") {
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(0.0, forKey: kCIInputSaturationKey)
        filter.setValue(1.1, forKey: kCIInputContrastKey)
        filter.setValue(0.0, forKey: kCIInputBrightnessKey)
        if let output = filter.outputImage { ciImage = output }
    }
    if let filter = CIFilter(name: "CISharpenLuminance") {
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(0.4, forKey: kCIInputSharpnessKey)
        if let output = filter.outputImage { ciImage = output }
    }
    guard ciImage.extent.width > 1, ciImage.extent.height > 1,
          let result = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return cgImage }
    return result
}

// Experiment: upscale → grayscale → flat-field illumination normalize (divide by
// a heavy blur) → Otsu binarization. The research-recommended pipeline for faint
// thermal text. Goal: recover digits Vision drops (SKK "6", SHII ".99").
func binarized(_ cgImage: CGImage) -> CGImage {
    var ci = CIImage(cgImage: cgImage)
    let targetWidth: CGFloat = 2400
    if ci.extent.width > 1, ci.extent.width < targetWidth, let f = CIFilter(name: "CILanczosScaleTransform") {
        f.setValue(ci, forKey: kCIInputImageKey)
        f.setValue(min(2.5, targetWidth / ci.extent.width), forKey: kCIInputScaleKey)
        f.setValue(1.0, forKey: kCIInputAspectRatioKey)
        if let o = f.outputImage { ci = o }
    }
    if let f = CIFilter(name: "CIColorControls") {
        f.setValue(ci, forKey: kCIInputImageKey)
        f.setValue(0.0, forKey: kCIInputSaturationKey)
        if let o = f.outputImage { ci = o }
    }
    // Flat-field: divide by a heavily blurred copy to even out faint/dark regions.
    let extent = ci.extent
    if let blur = CIFilter(name: "CIGaussianBlur"), let divide = CIFilter(name: "CIDivideBlendMode") {
        blur.setValue(ci, forKey: kCIInputImageKey)
        blur.setValue(20.0, forKey: kCIInputRadiusKey)
        if let bg = blur.outputImage?.cropped(to: extent) {
            divide.setValue(ci, forKey: kCIInputImageKey)
            divide.setValue(bg, forKey: kCIInputBackgroundImageKey)
            if let o = divide.outputImage { ci = o }
        }
    }
    if let f = CIFilter(name: "CIColorThresholdOtsu") {
        f.setValue(ci, forKey: kCIInputImageKey)
        if let o = f.outputImage { ci = o }
    }
    guard ci.extent.width > 1, ci.extent.height > 1,
          let result = ciContext.createCGImage(ci, from: ci.extent) else { return cgImage }
    return result
}

func recognizeLines(in cgImage: CGImage, orientation: CGImagePropertyOrientation = .up) throws -> [OCRLine] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.recognitionLanguages = ["en-US", "zh-Hans"]
    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
    try handler.perform([request])
    return (request.results ?? []).compactMap { observation -> OCRLine? in
        guard let text = observation.topCandidates(1).first?.string else { return nil }
        let box = observation.boundingBox
        return OCRLine(text: text, x: box.minX, y: box.minY, width: box.width, height: box.height)
    }
}

// --- run ---
guard CommandLine.arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: ReceiptOCRDiag <image|layout.json> [--rectify] [--enhance]\n".utf8))
    exit(2)
}
let path = CommandLine.arguments[1]

let lines: [OCRLine]
if path.hasSuffix(".json") {
    // Replay a real-device OCRLayout dump verbatim (skips Vision entirely).
    guard let data = FileManager.default.contents(atPath: path),
          let layout = try? JSONDecoder().decode(OCRLayout.self, from: data) else {
        FileHandle.standardError.write(Data("cannot decode OCRLayout JSON at \(path)\n".utf8))
        exit(1)
    }
    lines = layout.lines
    print("=== LAYOUT (replayed from JSON) ===")
    print("path: \(path)")
    print("raw boxes: \(lines.count)")
} else {
    guard let (cg, orientation) = loadCGImage(path) else {
        FileHandle.standardError.write(Data("cannot load image at \(path)\n".utf8))
        exit(1)
    }
    // Default mirrors the app: OCR the original pixels with Vision applying the
    // orientation (no warp). --rectify / --enhance / --binarize are opt-in experiments.
    let doRectify = CommandLine.arguments.contains("--rectify")
    let doEnhance = CommandLine.arguments.contains("--enhance")
    let doBinarize = CommandLine.arguments.contains("--binarize")
    let base: CGImage
    if doRectify {
        let upright = uprightImage(cg, orientation: orientation)
        base = rectifiedDocument(in: upright) ?? upright
    } else {
        base = cg
    }
    let prepared: CGImage = doBinarize ? binarized(base) : (doEnhance ? enhancedForOCR(base) : base)
    do {
        lines = try recognizeLines(in: prepared, orientation: doRectify ? .up : orientation)
    } catch {
        FileHandle.standardError.write(Data("OCR failed: \(error)\n".utf8))
        exit(1)
    }
    print("=== IMAGE ===")
    print("path: \(path)")
    print("orientation: \(orientation.rawValue)  rectify: \(doRectify)  enhanced: \(doEnhance)  binarize: \(doBinarize)  raw boxes: \(lines.count)")
}

// OCRLayoutSorter.sorted == groupedRows flattened (app applies this before storing)
let sorted = OCRRowComposer.groupedRows(from: lines).flatMap { $0 }

print("\n=== RAW BOXES (reading order: top→bottom, left→right) ===")
print("  #  yTop    yBot    x      w      text")
for (i, l) in sorted.enumerated() {
    let yTop = l.y + l.height
    print(String(format: "%3d  %.4f  %.4f  %.4f  %.4f  %@", i, yTop, l.y, l.x, l.width, l.text))
}

print("\n=== GROUPED ROWS (visual rows, pre-stitch) ===")
for (i, row) in OCRRowComposer.groupedRows(from: lines).enumerated() {
    let joined = row.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    if !joined.isEmpty { print(String(format: "%3d  %@", i, joined)) }
}

let composed = OCRRowComposer.composedRows(from: lines)
print("\n=== COMPOSED ROWS (post-stitch — this is what DeepSeek sees) ===")
for (i, row) in composed.enumerated() {
    print(String(format: "%3d  %@", i, row))
}

// Trailing-amount sum vs SUBTOTAL: a quick serialization smell test.
func trailingAmount(_ s: String) -> Double? {
    guard let r = s.range(of: #"-?\$?\d{1,3}(,\d{3})*(\.\d{1,2})\s*-?\s*$"#, options: .regularExpression) else { return nil }
    let cleaned = s[r].replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " -"))
    return Double(cleaned)
}
func amountIn(_ s: String) -> Double? {
    let matches = s.matches(of: try! Regex(#"\d{1,3}(,\d{3})*\.\d{2}"#)).map { String(s[$0.range]).replacingOccurrences(of: ",", with: "") }
    return matches.last.flatMap { Double($0) }
}
var printedSubtotal: Double?
for row in composed {
    let u = row.uppercased()
    if u.contains("SUBTOTAL") || u.contains("SUB TOTAL") { printedSubtotal = amountIn(row) }
}
let itemRows = composed.filter { row in
    let u = row.uppercased()
    if u.contains("SUBTOTAL") || u.contains("TOTAL") || u.contains("TAX") || u.contains("ITEM COUNT") || u.contains("CHANGE") || u.contains("BALANCE") { return false }
    return trailingAmount(row) != nil
}
let sum = itemRows.compactMap { trailingAmount($0) }.reduce(0, +)
print("\n=== SUM CHECK ===")
print(String(format: "item-like rows: %d   sum of trailing amounts: %.2f", itemRows.count, sum))
if let st = printedSubtotal { print(String(format: "printed SUBTOTAL: %.2f   delta: %.2f", st, sum - st)) }
else { print("printed SUBTOTAL: (not found)") }
