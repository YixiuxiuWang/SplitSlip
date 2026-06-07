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

    func testAPIKeyStoreFailureShowsSettingsFailureMessage() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test", loadError: TestError.expected)
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.errorMessage, "读取 API Key 失败，请到设置中重新保存")
        XCTAssertFalse(viewModel.isProcessing)
    }

    func testRequestPreparationFailureShowsParsePreparationMessage() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _, _ in
            throw TestError.expected
        }

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.errorMessage, "准备 DeepSeek 解析请求失败，请重试")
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

private final class StubReceiptOCRService: ReceiptOCRServicing, @unchecked Sendable {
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
    private let loadError: Error?

    init(apiKey: String?, loadError: Error? = nil) {
        self.apiKey = apiKey
        self.loadError = loadError
    }

    func loadAPIKey() throws -> String? {
        if let loadError {
            throw loadError
        }
        return apiKey
    }

    func saveAPIKey(_ value: String) throws {}
}
