import CoreImage
import Foundation
import ImageIO
import UIKit
import Vision
import ReceiptSplitterCore

enum VisionReceiptTilePlanningError: LocalizedError, Equatable, Sendable {
    case invalidSourceSize(width: Int, height: Int)
    case sourceWidthExceedsPixelCap(width: Int, maximumTilePixels: Int)

    var errorDescription: String? {
        switch self {
        case let .invalidSourceSize(width, height):
            "Vision纵向切片的源图尺寸无效：\(width)×\(height)"
        case let .sourceWidthExceedsPixelCap(width, maximumTilePixels):
            "Vision纵向切片失败：源图宽度\(width)无法在4MP上限（\(maximumTilePixels)像素）内容纳一行"
        }
    }
}

struct VisionReceiptTile: Equatable, Sendable {
    let index: Int
    let sourceY: Int
    let width: Int
    let height: Int
    let ownershipStart: Double
    let ownershipEnd: Double
    let ownsBottomEndpoint: Bool

    var pixelCount: Int64 {
        Int64(width) * Int64(height)
    }

    func owns(globalTopCenter: Double) -> Bool {
        guard globalTopCenter >= ownershipStart else { return false }
        return ownsBottomEndpoint
            ? globalTopCenter <= ownershipEnd
            : globalTopCenter < ownershipEnd
    }
}

struct VisionReceiptTilePlan: Equatable, Sendable {
    let sourceWidth: Int
    let sourceHeight: Int
    let maximumTilePixels: Int
    let tileHeight: Int
    let overlap: Int
    let stride: Int
    let tiles: [VisionReceiptTile]

    func ownerIndex(forGlobalTopCenter center: Double) -> Int? {
        tiles.first { $0.owns(globalTopCenter: center) }?.index
    }

    var diagnosticNote: String {
        let sizes = tiles
            .map { "\($0.width)×\($0.height)" }
            .joined(separator: "+")
        return "OCR路径=Apple Vision纵向重叠切片，自适应=是，切片=\(tiles.count)，尺寸=\(sizes)，4MP上限=每片\(maximumTilePixels)像素"
    }
}

enum VisionReceiptTilePlanner {
    static let maximumTilePixels = 4_000_000
    private static let maximumTileHeight = 2_800
    private static let maximumOverlap = 600

    static func plan(sourceWidth: Int, sourceHeight: Int) throws -> VisionReceiptTilePlan {
        guard sourceWidth > 0, sourceHeight > 0 else {
            throw VisionReceiptTilePlanningError.invalidSourceSize(
                width: sourceWidth,
                height: sourceHeight
            )
        }
        guard sourceWidth <= maximumTilePixels else {
            throw VisionReceiptTilePlanningError.sourceWidthExceedsPixelCap(
                width: sourceWidth,
                maximumTilePixels: maximumTilePixels
            )
        }

        let pixelLimitedHeight = maximumTilePixels / sourceWidth
        let tileHeight = min(maximumTileHeight, min(pixelLimitedHeight, sourceHeight))
        guard tileHeight > 0 else {
            throw VisionReceiptTilePlanningError.sourceWidthExceedsPixelCap(
                width: sourceWidth,
                maximumTilePixels: maximumTilePixels
            )
        }
        let overlap = min(maximumOverlap, tileHeight / 4)
        let stride = tileHeight - overlap
        let finalStart = sourceHeight - tileHeight
        var starts = [0]

        while let current = starts.last, current < finalStart {
            let remaining = finalStart - current
            let next = stride >= remaining ? finalStart : current + stride
            guard next > current else { break }
            starts.append(next)
        }

        let boundaries = zip(starts, starts.dropFirst()).map { leftStart, rightStart in
            (Double(leftStart) + Double(tileHeight) + Double(rightStart)) / 2
        }
        let tiles = starts.enumerated().map { offset, sourceY in
            VisionReceiptTile(
                index: offset,
                sourceY: sourceY,
                width: sourceWidth,
                height: tileHeight,
                ownershipStart: offset == 0 ? 0 : boundaries[offset - 1],
                ownershipEnd: offset == starts.count - 1
                    ? Double(sourceHeight)
                    : boundaries[offset],
                ownsBottomEndpoint: offset == starts.count - 1
            )
        }

        return VisionReceiptTilePlan(
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight,
            maximumTilePixels: maximumTilePixels,
            tileHeight: tileHeight,
            overlap: overlap,
            stride: stride,
            tiles: tiles
        )
    }
}

struct VisionReceiptTileCoordinateMapper: Equatable, Sendable {
    let sourceY: Int
    let tileHeight: Int
    let fullHeight: Int

    func globalBoundingBox(for localBox: CGRect) -> CGRect {
        let fullHeight = CGFloat(self.fullHeight)
        let heightScale = CGFloat(tileHeight) / fullHeight
        let bottomOffset = CGFloat(self.fullHeight - sourceY - tileHeight) / fullHeight
        return CGRect(
            x: localBox.minX,
            y: bottomOffset + localBox.minY * heightScale,
            width: localBox.width,
            height: localBox.height * heightScale
        )
    }

    func globalTopCenter(for localBox: CGRect) -> Double {
        Double(sourceY) + (1 - Double(localBox.midY)) * Double(tileHeight)
    }

    func distanceFromCropEdge(for localBox: CGRect) -> Double {
        let sourceY = Double(self.sourceY)
        let tileHeight = Double(self.tileHeight)
        let globalTop = sourceY + (1 - Double(localBox.maxY)) * tileHeight
        let globalBottom = sourceY + (1 - Double(localBox.minY)) * tileHeight
        return max(
            0,
            min(globalTop - sourceY, (sourceY + tileHeight) - globalBottom)
        )
    }

    func globalSlope(bottomLeft: CGPoint, bottomRight: CGPoint) -> Double {
        let dx = Double(bottomRight.x - bottomLeft.x)
        guard abs(dx) > 1e-12 else { return 0 }
        let localSlope = Double(bottomRight.y - bottomLeft.y) / dx
        return localSlope * Double(tileHeight) / Double(fullHeight)
    }
}

enum VisionReceiptTokenization {
    static func nonWhitespaceRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var tokenStart: String.Index?
        var index = text.startIndex

        while index < text.endIndex {
            if text[index].isWhitespace {
                if let start = tokenStart {
                    ranges.append(start..<index)
                    tokenStart = nil
                }
            } else if tokenStart == nil {
                tokenStart = index
            }
            index = text.index(after: index)
        }
        if let tokenStart {
            ranges.append(tokenStart..<text.endIndex)
        }
        return ranges
    }
}

struct VisionReceiptTextGeometry: Equatable, Sendable {
    let boundingBox: CGRect
    let bottomLeft: CGPoint
    let bottomRight: CGPoint
}

enum VisionReceiptTokenBuilder {
    static func lines(
        text: String,
        lineGeometry: VisionReceiptTextGeometry,
        mapper: VisionReceiptTileCoordinateMapper,
        tokenGeometry: (Range<String.Index>) -> VisionReceiptTextGeometry?
    ) -> [OCRLine] {
        let ranges = VisionReceiptTokenization.nonWhitespaceRanges(in: text)
        guard !ranges.isEmpty else { return [] }

        var tokens: [OCRLine] = []
        for range in ranges {
            guard let geometry = tokenGeometry(range) else {
                return [line(text: text, geometry: lineGeometry, mapper: mapper)]
            }
            tokens.append(
                line(
                    text: String(text[range]),
                    geometry: geometry,
                    mapper: mapper
                )
            )
        }
        return tokens
    }

    private static func line(
        text: String,
        geometry: VisionReceiptTextGeometry,
        mapper: VisionReceiptTileCoordinateMapper
    ) -> OCRLine {
        let box = mapper.globalBoundingBox(for: geometry.boundingBox)
        return OCRLine(
            text: text,
            x: Double(box.minX),
            y: Double(box.minY),
            width: Double(box.width),
            height: Double(box.height),
            slope: mapper.globalSlope(
                bottomLeft: geometry.bottomLeft,
                bottomRight: geometry.bottomRight
            )
        )
    }
}

struct VisionReceiptLineCandidate: Equatable, Sendable {
    let tileIndex: Int
    let text: String
    let lineBox: CGRect
    let distanceFromCropEdge: Double
    let tokens: [OCRLine]
}

enum VisionReceiptLineDeduplicator {
    private static let highOverlapThreshold = 0.8

    static func selected(from candidates: [VisionReceiptLineCandidate]) -> [VisionReceiptLineCandidate] {
        let prioritized = candidates.enumerated().sorted { left, right in
            if left.element.distanceFromCropEdge != right.element.distanceFromCropEdge {
                return left.element.distanceFromCropEdge > right.element.distanceFromCropEdge
            }
            if left.element.tileIndex != right.element.tileIndex {
                return left.element.tileIndex < right.element.tileIndex
            }
            return left.offset < right.offset
        }
        var kept: [(offset: Int, candidate: VisionReceiptLineCandidate)] = []

        for item in prioritized {
            let isCrossTileDuplicate = kept.contains { selected in
                selected.candidate.tileIndex != item.element.tileIndex
                    && hasHighOverlap(selected.candidate.lineBox, item.element.lineBox)
            }
            if !isCrossTileDuplicate {
                kept.append((offset: item.offset, candidate: item.element))
            }
        }

        return kept.sorted { $0.offset < $1.offset }.map(\.candidate)
    }

    private static func hasHighOverlap(_ first: CGRect, _ second: CGRect) -> Bool {
        guard first.width > 0, first.height > 0, second.width > 0, second.height > 0 else {
            return false
        }
        let intersection = first.intersection(second)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return false
        }
        let smallerArea = min(first.width * first.height, second.width * second.height)
        return intersection.width * intersection.height / smallerArea >= highOverlapThreshold
    }
}

enum VisionReceiptCurrencyGlyphNormalizer {
    static func normalizing(_ line: OCRLine) -> OCRLine {
        let pattern = #"^S[0-9]{1,3}[.,][0-9]{2}$"#
        guard line.x > 0.5,
              line.text.range(of: pattern, options: .regularExpression)
                == line.text.startIndex..<line.text.endIndex else {
            return line
        }

        return OCRLine(
            text: "$\(line.text.dropFirst())",
            x: line.x,
            y: line.y,
            width: line.width,
            height: line.height,
            slope: line.slope
        )
    }
}

enum VisionReceiptTiledOCRError: LocalizedError, Equatable, Sendable {
    case cropFailed(tileIndex: Int, sourceY: Int, width: Int, height: Int)

    var errorDescription: String? {
        switch self {
        case let .cropFailed(tileIndex, sourceY, width, height):
            "Vision第\(tileIndex + 1)片裁剪失败：y=\(sourceY)，尺寸=\(width)×\(height)"
        }
    }
}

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

    static func recognizeVerticalTiles(
        in cgImage: CGImage,
        plan: VisionReceiptTilePlan
    ) throws -> [OCRLine] {
        var candidates: [VisionReceiptLineCandidate] = []

        // Vision requests are intentionally performed one tile at a time so the
        // service never retains multiple recognition rasters concurrently.
        for tile in plan.tiles {
            let cropRect = CGRect(
                x: 0,
                y: tile.sourceY,
                width: tile.width,
                height: tile.height
            )
            guard let crop = cgImage.cropping(to: cropRect) else {
                throw VisionReceiptTiledOCRError.cropFailed(
                    tileIndex: tile.index,
                    sourceY: tile.sourceY,
                    width: tile.width,
                    height: tile.height
                )
            }

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US", "zh-Hans"]
            let handler = VNImageRequestHandler(cgImage: crop, orientation: .up, options: [:])
            try handler.perform([request])

            let mapper = VisionReceiptTileCoordinateMapper(
                sourceY: tile.sourceY,
                tileHeight: tile.height,
                fullHeight: plan.sourceHeight
            )
            for observation in request.results ?? [] {
                guard let recognized = observation.topCandidates(1).first else { continue }
                let lineGeometry = textGeometry(from: observation)
                let globalTopCenter = mapper.globalTopCenter(for: lineGeometry.boundingBox)

                // Ownership is based on the whole observation before its text is
                // split into tokens. This prevents one physical line being split
                // between neighboring tiles.
                guard tile.owns(globalTopCenter: globalTopCenter) else { continue }

                let distanceFromCropEdge = mapper.distanceFromCropEdge(
                    for: lineGeometry.boundingBox
                )
                let tokens = VisionReceiptTokenBuilder.lines(
                    text: recognized.string,
                    lineGeometry: lineGeometry,
                    mapper: mapper,
                    tokenGeometry: { range in
                        guard let rectangle = try? recognized.boundingBox(for: range) else {
                            return nil
                        }
                        return textGeometry(from: rectangle)
                    }
                )
                guard !tokens.isEmpty else { continue }
                candidates.append(
                    VisionReceiptLineCandidate(
                        tileIndex: tile.index,
                        text: recognized.string,
                        lineBox: mapper.globalBoundingBox(for: lineGeometry.boundingBox),
                        distanceFromCropEdge: distanceFromCropEdge,
                        tokens: tokens
                    )
                )
            }
        }

        return VisionReceiptLineDeduplicator
            .selected(from: candidates)
            .flatMap(\.tokens)
            .map(VisionReceiptCurrencyGlyphNormalizer.normalizing)
    }

    private static func textGeometry(from observation: VNRectangleObservation) -> VisionReceiptTextGeometry {
        VisionReceiptTextGeometry(
            boundingBox: observation.boundingBox,
            bottomLeft: observation.bottomLeft,
            bottomRight: observation.bottomRight
        )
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
