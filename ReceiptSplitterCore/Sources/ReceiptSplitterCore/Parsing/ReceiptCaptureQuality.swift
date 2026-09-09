import Foundation

/// 拍摄质量闸门：在解析之前就告诉用户「这张拍得不够，重拍会准很多」。
///
/// 2026-09-08 实测的依据。同一张 Great Wall 淡墨热敏小票：
///
/// | 送进识别器的尺寸 | 每字符像素宽 | 15 个商品金额读对 |
/// |---|---|---|
/// | 2250×3000（旧的降采样） | 19.7 | 5 |
/// | 4284×5712（原图）       | 37.5 | 9 |
///
/// 差别不在算法，在**每个字符落到多少像素上**。而那取决于两件事：照片本身的分辨率，
/// 以及小票在取景框里占多大——那张票只占画面约三分之一宽，等于先把分辨率打了三折。
///
/// 后者用户一抬手就能改，且改动幅度远大于任何后处理：靠近拍到填满取景框，
/// 每字符能从 20px 拉到 100px 以上。所以与其在解析层补救，不如在拍摄时就说清楚。
public enum ReceiptCaptureQuality {
    /// 每字符像素宽的判据。
    ///
    /// 20px 是实测的失败档（`$` 被读成 `9` 或 `5`），37px 是实测的可用档。
    /// 阈值取 26：明显低于可用档才提示，避免对将将够用的照片唠叨。
    public static let usableCharacterWidth: Double = 26

    /// 文字在画面里占的宽度比例。低于这个值说明小票拍得太小或太远。
    public static let usableFrameCoverage: Double = 0.55

    public enum Verdict: Equatable, Sendable {
        case usable
        /// 字太小——分辨率不够或拍得太远。带上实测值，便于提示里说人话。
        case charactersTooSmall(pixelsPerCharacter: Double)
        /// 小票只占了画面一小块，放大拍能直接换来分辨率。
        case receiptTooSmallInFrame(coverage: Double)
        /// 没认出足够的文字，判断不了——不要在这种情况下瞎猜原因。
        case notEnoughText
    }

    /// - Parameters:
    ///   - lines: 归一化坐标的识别结果。
    ///   - imagePixelWidth: 送进识别器那张图的像素宽（不是原始照片，是实际识别的那张）。
    public static func evaluate(lines: [OCRLine], imagePixelWidth: Int) -> Verdict {
        let measurable = lines.filter { $0.width > 0 && !$0.text.isEmpty && $0.text.count >= 2 }
        guard measurable.count >= 12, imagePixelWidth > 0 else { return .notEnoughText }

        let left = measurable.map(\.x).min() ?? 0
        let right = measurable.map { $0.x + $0.width }.max() ?? 0
        let coverage = max(0, min(1, right - left))

        // 逐词算「这个词有多宽 ÷ 它有几个字符」，再取中位数。用中位数而不是均值，
        // 是因为价格列那种两三个字符的短词会把均值拉偏。
        let widths = measurable
            .map { Double(imagePixelWidth) * $0.width / Double($0.text.count) }
            .sorted()
        let pixelsPerCharacter = widths[widths.count / 2]

        if pixelsPerCharacter < usableCharacterWidth {
            // 字小有两种成因，能分清就分清：小票只占一小块时，"靠近点拍"比
            // "换个清楚的相机"是更可行的建议。
            if coverage < usableFrameCoverage {
                return .receiptTooSmallInFrame(coverage: coverage)
            }
            return .charactersTooSmall(pixelsPerCharacter: pixelsPerCharacter)
        }
        return .usable
    }
}

extension ReceiptCaptureQuality.Verdict {
    /// 给用户看的一句话。只说能动手改的事，不解释原理。
    public var advice: String? {
        switch self {
        case .usable, .notEnoughText:
            return nil
        case .receiptTooSmallInFrame:
            return "小票在画面里太小了。靠近一点、让它填满取景框，识别会准很多；太长就分段拍，每段留一点重叠。"
        case .charactersTooSmall:
            return "字迹拍得偏小。把小票展平、靠近一点重拍，淡墨的价格更容易读准。"
        }
    }
}
