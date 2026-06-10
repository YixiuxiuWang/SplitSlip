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
        defer { isProcessing = false }

        let layout: OCRLayout
        do {
            layout = try await ocrService.recognizeReceipt(in: image)
        } catch {
            errorMessage = "识别失败，请重试或手动录入"
            return
        }

        let apiKey: String
        do {
            apiKey = try apiKeyStore.loadAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            errorMessage = "读取 API Key 失败，请到设置中重新保存"
            return
        }

        guard !apiKey.isEmpty else {
            errorMessage = "请先在设置中填写 DeepSeek API Key"
            return
        }

        do {
            parsedReceipt = try await deepSeekReceiptParser(apiKey, layout, selectedCurrency, [])
        } catch {
            errorMessage = "DeepSeek 解析失败，请重试"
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
