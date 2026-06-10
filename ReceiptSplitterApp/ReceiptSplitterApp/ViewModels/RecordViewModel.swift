import Observation
import ReceiptSplitterCore
import UIKit

typealias DeepSeekReceiptParsing = (String, OCRLayout, Currency, [String]) async throws -> ParsedReceipt

@MainActor
@Observable
final class RecordViewModel {
    var selectedCurrency: Currency
    var isProcessing = false
    var parsedReceipt: ParsedReceipt?
    var errorMessage: String?
    private(set) var pendingOCRLayout: OCRLayout?

    var canRetryParse: Bool {
        pendingOCRLayout != nil && parsedReceipt == nil && !isProcessing
    }

    private let ocrService: ReceiptOCRServicing
    private let apiKeyStore: APIKeyStoring
    private let deepSeekReceiptParser: DeepSeekReceiptParsing

    init(
        selectedCurrency: Currency = UserDefaultsAppSettingsStore().loadDefaultCurrency(),
        ocrService: ReceiptOCRServicing = VisionReceiptOCRService(),
        apiKeyStore: APIKeyStoring = KeychainAPIKeyStore(),
        deepSeekReceiptParser: @escaping DeepSeekReceiptParsing = { apiKey, layout, currency, peopleNames in
            try await DeepSeekReceiptParser(apiKey: apiKey).parse(layout: layout, currency: currency, peopleNames: peopleNames)
        }
    ) {
        self.selectedCurrency = selectedCurrency
        self.ocrService = ocrService
        self.apiKeyStore = apiKeyStore
        self.deepSeekReceiptParser = deepSeekReceiptParser
    }

    func process(image: UIImage) async {
        isProcessing = true
        errorMessage = nil
        parsedReceipt = nil
        pendingOCRLayout = nil
        defer { isProcessing = false }

        let layout: OCRLayout
        do {
            layout = try await ocrService.recognizeReceipt(in: image)
        } catch {
            errorMessage = "识别失败，请重试或手动录入"
            return
        }

        pendingOCRLayout = layout
        await parse(layout: layout)
    }

    func retryParse() async {
        guard let layout = pendingOCRLayout, !isProcessing else { return }
        isProcessing = true
        errorMessage = nil
        defer { isProcessing = false }

        await parse(layout: layout)
    }

    private func parse(layout: OCRLayout) async {
        let apiKey: String
        do {
            apiKey = try apiKeyStore.loadAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            errorMessage = "读取 API Key 失败，请到设置中重新保存。OCR 结果已保留，可重试"
            return
        }

        guard !apiKey.isEmpty else {
            errorMessage = "请先在设置中填写 DeepSeek API Key。OCR 结果已保留，可重试"
            return
        }

        do {
            parsedReceipt = try await deepSeekReceiptParser(apiKey, layout, selectedCurrency, [])
            pendingOCRLayout = nil
        } catch {
            errorMessage = "DeepSeek 解析失败。OCR 结果已保留，可重试"
            return
        }
    }

    func process(imageData: Data?) async {
        guard let imageData, let image = UIImage(data: imageData) else {
            errorMessage = "图片读取失败，请重试或手动录入"
            isProcessing = false
            return
        }

        await process(image: image)
    }
}
