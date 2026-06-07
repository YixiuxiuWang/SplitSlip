import Observation
import ReceiptSplitterCore
import UIKit

typealias DeepSeekRequestBuilding = (String, OCRLayout, Currency, [String]) throws -> URLRequest

@MainActor
@Observable
final class RecordViewModel {
    var selectedCurrency: Currency = .usd
    var isProcessing = false
    var parsedReceipt: ParsedReceipt?
    var errorMessage: String?

    private let ocrService: ReceiptOCRServicing
    private let apiKeyStore: APIKeyStoring
    private let deepSeekRequestBuilder: DeepSeekRequestBuilding

    init(
        ocrService: ReceiptOCRServicing = VisionReceiptOCRService(),
        apiKeyStore: APIKeyStoring = KeychainAPIKeyStore(),
        deepSeekRequestBuilder: @escaping DeepSeekRequestBuilding = { apiKey, layout, currency, peopleNames in
            try DeepSeekReceiptParser(apiKey: apiKey).makeRequest(layout: layout, currency: currency, peopleNames: peopleNames)
        }
    ) {
        self.ocrService = ocrService
        self.apiKeyStore = apiKeyStore
        self.deepSeekRequestBuilder = deepSeekRequestBuilder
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
            _ = try deepSeekRequestBuilder(apiKey, layout, selectedCurrency, [])
        } catch {
            errorMessage = "准备 DeepSeek 解析请求失败，请重试"
            return
        }

        errorMessage = "OCR 已完成，已准备 DeepSeek 解析请求"
    }
}
