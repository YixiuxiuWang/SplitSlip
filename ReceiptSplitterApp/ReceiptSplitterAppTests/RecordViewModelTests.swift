import UIKit
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

@MainActor
final class RecordViewModelTests: XCTestCase {
    func testMissingAPIKeyAfterOCRShowsSettingsMessageAndStopsProcessing() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: nil)
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(ocr.recognizeCallCount, 1)
        XCTAssertEqual(viewModel.errorMessage, "请先在设置中填写 DeepSeek API Key")
        XCTAssertFalse(viewModel.isProcessing)
    }

    func testOCRFailureShowsRecognitionFailureAndStopsProcessing() async {
        let ocr = StubReceiptOCRService(result: .failure(TestError.expected))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.errorMessage, "识别失败，请重试或手动录入")
        XCTAssertFalse(viewModel.isProcessing)
    }

    func testSuccessfulOCRWithAPIKeyPreparesDeepSeekRequestAndKeepsSelectedCurrency() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)
        viewModel.selectedCurrency = .rmb

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.selectedCurrency, .rmb)
        XCTAssertEqual(viewModel.errorMessage, "OCR 已完成，已准备 DeepSeek 解析请求")
        XCTAssertFalse(viewModel.isProcessing)
    }

    private var sampleLayout: OCRLayout {
        OCRLayout(lines: [
            OCRLine(text: "MILK 5.00", x: 0.1, y: 0.8, width: 0.4, height: 0.04)
        ])
    }

    private func makeTestImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }
}

private enum TestError: Error {
    case expected
}

private final class StubReceiptOCRService: ReceiptOCRServicing {
    private let result: Result<OCRLayout, Error>
    private(set) var recognizeCallCount = 0

    init(result: Result<OCRLayout, Error>) {
        self.result = result
    }

    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout {
        recognizeCallCount += 1
        return try result.get()
    }
}

private final class StubAPIKeyStore: APIKeyStoring {
    private let apiKey: String?

    init(apiKey: String?) {
        self.apiKey = apiKey
    }

    func loadAPIKey() throws -> String? {
        apiKey
    }

    func saveAPIKey(_ value: String) throws {}
}
