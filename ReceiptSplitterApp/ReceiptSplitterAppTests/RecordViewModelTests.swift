import UIKit
import XCTest
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

@MainActor
final class RecordViewModelTests: XCTestCase {
    func testInitialSelectedCurrencyUsesInjectedDefaultCurrency() {
        let viewModel = RecordViewModel(selectedCurrency: .rmb)

        XCTAssertEqual(viewModel.selectedCurrency, .rmb)
    }

    func testMissingAPIKeyAfterOCRShowsSettingsMessageAndStopsProcessing() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: nil)
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(ocr.recognizeCallCount, 1)
        XCTAssertEqual(viewModel.errorMessage, "请先在设置中填写 DeepSeek API Key。OCR 结果已保留，可重试")
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertTrue(viewModel.canRetryParse)
    }

    func testOCRFailureShowsRecognitionFailureAndStopsProcessing() async {
        let ocr = StubReceiptOCRService(result: .failure(TestError.expected))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.errorMessage, "识别失败，请重试或手动录入")
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertFalse(viewModel.canRetryParse)
    }

    func testSuccessfulOCRWithAPIKeyParsesReceiptAndKeepsSelectedCurrency() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { apiKey, layout, currency in
            XCTAssertEqual(apiKey, "sk-test")
            XCTAssertEqual(layout, self.sampleLayout)
            XCTAssertEqual(currency, .rmb)
            return self.sampleParsedReceipt
        }
        viewModel.selectedCurrency = .rmb

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.selectedCurrency, .rmb)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).merchantName, "早市")
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertFalse(viewModel.canRetryParse)
    }

    func testParseAppliesItemNameTranslatorToParsedReceipt() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let englishReceipt = ParsedReceipt(
            merchantName: "99 Ranch",
            dateISO8601: "2026-06-10",
            currency: .usd,
            items: [ParsedReceiptItem(name: "SYNEAR DUMPLING", quantity: 1, amountMinor: 369, sourceLine: "SYNEAR DUMPLING $3.69")],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 369,
            unassignedAmountLines: []
        )
        let viewModel = RecordViewModel(
            ocrService: ocr,
            apiKeyStore: keyStore,
            deepSeekReceiptParser: { _, _, _ in englishReceipt },
            receiptItemNamesTranslator: { apiKey, receipt in
                XCTAssertEqual(apiKey, "sk-test")
                var translated = receipt
                translated.items[0].name = "思念水饺"
                return translated
            }
        )

        await viewModel.process(image: makeTestImage())

        let parsed = try XCTUnwrap(viewModel.parsedReceipt)
        XCTAssertEqual(parsed.items.map(\.name), ["思念水饺"])
        XCTAssertEqual(parsed.items.map(\.sourceLine), ["SYNEAR DUMPLING $3.69"])
        XCTAssertNil(viewModel.errorMessage)
    }

    func testParseFailureMessagesSurfaceUnderlyingCause() async {
        let cases: [(Error, String)] = [
            (DeepSeekReceiptParserError.invalidStatusCode(400), "DeepSeek 拒绝了请求（状态码 400）。OCR 结果已保留，可重试"),
            (DeepSeekReceiptParserError.missingContent, "DeepSeek 返回了空结果，请重试。OCR 结果已保留"),
            (DecodingError.dataCorrupted(DecodingError.Context(codingPath: [], debugDescription: "bad json")),
             "DeepSeek 返回的内容格式无法解析，请重试。OCR 结果已保留")
        ]

        for (thrownError, expectedMessage) in cases {
            let ocr = StubReceiptOCRService(result: .success(sampleLayout))
            let keyStore = StubAPIKeyStore(apiKey: "sk-test")
            let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
                throw thrownError
            }

            await viewModel.process(image: makeTestImage())

            XCTAssertEqual(viewModel.errorMessage, expectedMessage)
        }
    }

    func testAPIKeyStoreFailureShowsSettingsFailureMessage() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test", loadError: TestError.expected)
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(image: makeTestImage())

        XCTAssertEqual(viewModel.errorMessage, "读取 API Key 失败，请到设置中重新保存。OCR 结果已保留，可重试")
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertTrue(viewModel.canRetryParse)
    }

    func testDeepSeekParseFailureShowsParseFailureMessageAndKeepsLayoutForRetry() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
            throw TestError.expected
        }

        await viewModel.process(image: makeTestImage())

        let message = try XCTUnwrap(viewModel.errorMessage)
        XCTAssertTrue(message.hasPrefix("DeepSeek 解析失败："), "兜底文案带上底层错误描述便于定位，实际：\(message)")
        XCTAssertTrue(message.hasSuffix("OCR 结果已保留，可重试"))
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertTrue(viewModel.canRetryParse)
        XCTAssertEqual(viewModel.pendingOCRLayout, sampleLayout)
    }

    func testRetryParseReusesPendingLayoutWithoutRerunningOCR() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        var shouldFail = true
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, layout, _ in
            if shouldFail {
                throw TestError.expected
            }
            XCTAssertEqual(layout, self.sampleLayout)
            return self.sampleParsedReceipt
        }

        await viewModel.process(image: makeTestImage())
        XCTAssertTrue(viewModel.canRetryParse)

        shouldFail = false
        await viewModel.retryParse()

        XCTAssertEqual(ocr.recognizeCallCount, 1)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(try XCTUnwrap(viewModel.parsedReceipt).merchantName, "早市")
        XCTAssertFalse(viewModel.canRetryParse)
        XCTAssertNil(viewModel.pendingOCRLayout)
    }

    func testRetryParseWithoutPendingLayoutDoesNothing() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        var parserCallCount = 0
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
            parserCallCount += 1
            return self.sampleParsedReceipt
        }

        await viewModel.retryParse()

        XCTAssertEqual(parserCallCount, 0)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testResetAfterReceiptSavedClearsDraftState() async throws {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore) { _, _, _ in
            self.sampleParsedReceipt
        }

        await viewModel.process(image: makeTestImage())
        XCTAssertNotNil(viewModel.parsedReceipt)

        viewModel.resetAfterReceiptSaved()

        XCTAssertNil(viewModel.parsedReceipt)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.pendingOCRLayout)
        XCTAssertFalse(viewModel.isProcessing)
        XCTAssertFalse(viewModel.canRetryParse)
    }

    func testInvalidImageDataShowsReadFailureAndDoesNotRunOCR() async {
        let ocr = StubReceiptOCRService(result: .success(sampleLayout))
        let keyStore = StubAPIKeyStore(apiKey: "sk-test")
        let viewModel = RecordViewModel(ocrService: ocr, apiKeyStore: keyStore)

        await viewModel.process(imageData: Data("not an image".utf8))

        XCTAssertEqual(ocr.recognizeCallCount, 0)
        XCTAssertEqual(viewModel.errorMessage, "图片读取失败，请重试或手动录入")
        XCTAssertFalse(viewModel.isProcessing)
    }

    private var sampleLayout: OCRLayout {
        OCRLayout(lines: [
            OCRLine(text: "MILK 5.00", x: 0.1, y: 0.8, width: 0.4, height: 0.04)
        ])
    }

    private var sampleParsedReceipt: ParsedReceipt {
        ParsedReceipt(
            merchantName: "早市",
            dateISO8601: "2026-06-07",
            currency: .rmb,
            items: [
                ParsedReceiptItem(name: "包子", quantity: 1, amountMinor: 750, sourceLine: "包子 7.50")
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 750,
            unassignedAmountLines: []
        )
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
