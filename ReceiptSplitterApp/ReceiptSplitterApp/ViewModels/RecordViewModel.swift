import Observation
import ReceiptSplitterCore
import UIKit

@Observable
final class RecordViewModel {
    var selectedCurrency: Currency = .usd
    var isProcessing = false
    var parsedReceipt: ParsedReceipt?
    var errorMessage: String?

    private let ocrService: ReceiptOCRServicing
    private let apiKeyStore: APIKeyStoring

    init(
        ocrService: ReceiptOCRServicing = VisionReceiptOCRService(),
        apiKeyStore: APIKeyStoring = KeychainAPIKeyStore()
    ) {
        self.ocrService = ocrService
        self.apiKeyStore = apiKeyStore
    }

    func process(image: UIImage) async {
        isProcessing = true
        errorMessage = nil
        parsedReceipt = nil
        defer { isProcessing = false }

        do {
            let layout = try await ocrService.recognizeReceipt(in: image)
            guard let apiKey = try apiKeyStore.loadAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !apiKey.isEmpty
            else {
                errorMessage = "请先在设置中填写 DeepSeek API Key"
                return
            }

            _ = try DeepSeekReceiptParser(apiKey: apiKey).makeRequest(
                layout: layout,
                currency: selectedCurrency,
                peopleNames: []
            )
            errorMessage = "OCR 已完成，已准备 DeepSeek 解析请求"
        } catch {
            errorMessage = "识别失败，请重试或手动录入"
        }
    }
}
