import XCTest
@testable import ReceiptSplitterCore

/// 夹具用 2026-09-08 那张 Great Wall 小票的真实几何：小票只占画面约 35% 宽，
/// 一个 5 字符的词归一化宽约 0.0438。同一组坐标换不同的识别尺寸，
/// 正好复现实测的两档——4284px 下 37.5px/字符（读对 9/15），
/// 2250px 下 19.7px/字符（读对 5/15）。
final class ReceiptCaptureQualityTests: XCTestCase {
    /// 小票横向占 0.33–0.68，和真机 dump 一致。
    private func receiptLines(count: Int = 20) -> [OCRLine] {
        (0..<count).map { index in
            OCRLine(
                text: "ITEMS",
                x: 0.33 + [0, 0.15, 0.3062][index % 3],
                y: 0.9 - Double(index) * 0.03,
                width: 0.0438,
                height: 0.011
            )
        }
    }

    func testFullResolutionPhotoIsUsable() {
        let verdict = ReceiptCaptureQuality.evaluate(lines: receiptLines(), imagePixelWidth: 4284)
        XCTAssertEqual(verdict, .usable, "37.5px/字符是实测能读对 9/15 的那一档")
    }

    /// 同一张票、同样的构图，只是识别前被降采样——这正是今天查出来的那个回退。
    func testSameFramingBecomesUnusableOnceDownscaled() {
        let verdict = ReceiptCaptureQuality.evaluate(lines: receiptLines(), imagePixelWidth: 2250)
        guard case let .receiptTooSmallInFrame(coverage) = verdict else {
            return XCTFail("19.7px/字符是实测只读对 5/15 的那一档，应当被拦下，实际：\(verdict)")
        }
        XCTAssertEqual(coverage, 0.35, accuracy: 0.02)
        XCTAssertNotNil(verdict.advice)
    }

    /// 小票已经填满画面却仍然字小，说明是分辨率不够而不是拍得远——
    /// 这两种成因给的建议不一样，别混。
    func testFullFrameButLowResolutionBlamesResolutionNotFraming() {
        let lines = (0..<20).map { index in
            OCRLine(
                text: "ITEMS",
                x: 0.04 + Double(index % 3) * 0.3,
                y: 0.9 - Double(index) * 0.03,
                width: 0.0438,
                height: 0.011
            )
        }
        guard case .charactersTooSmall = ReceiptCaptureQuality.evaluate(
            lines: lines, imagePixelWidth: 2250
        ) else {
            return XCTFail("填满画面时不该再建议「靠近一点」")
        }
    }

    /// 认出的字太少时不要瞎猜原因——空票、糊到没字、拍到桌面，都会走到这里。
    func testTooFewLinesRefusesToGuess() {
        XCTAssertEqual(
            ReceiptCaptureQuality.evaluate(lines: Array(receiptLines().prefix(4)), imagePixelWidth: 4284),
            .notEnoughText
        )
        XCTAssertNil(ReceiptCaptureQuality.Verdict.notEnoughText.advice)
    }

    func testZeroWidthImageIsNotEvaluated() {
        XCTAssertEqual(
            ReceiptCaptureQuality.evaluate(lines: receiptLines(), imagePixelWidth: 0),
            .notEnoughText
        )
    }
}
