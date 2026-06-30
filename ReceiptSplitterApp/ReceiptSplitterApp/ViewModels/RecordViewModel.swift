import Observation
import ReceiptSplitterCore
import UIKit

typealias DeepSeekReceiptParsing = (String, OCRLayout, Currency) async throws -> ParsedReceipt
typealias ReceiptItemNamesTranslating = (String, ParsedReceipt) async -> ParsedReceipt

@MainActor
@Observable
final class RecordViewModel {
    enum ProcessingStage: Int, CaseIterable, Sendable {
        case ocr
        case parsing
        case translating
    }

    var selectedCurrency: Currency
    var isProcessing = false
    private(set) var processingStatusText: String?
    private(set) var processingStage: ProcessingStage?
    var parsedReceipt: ParsedReceipt?
    var errorMessage: String?
    private(set) var pendingOCRLayout: OCRLayout?
    /// Last recognized layout, kept alive past a successful parse so the review
    /// screen can export the raw OCR for debugging (pendingOCRLayout is cleared
    /// once parsing succeeds). Reset on a new capture / after a receipt is saved.
    private(set) var lastOCRLayout: OCRLayout?

    var canRetryParse: Bool {
        pendingOCRLayout != nil && parsedReceipt == nil && !isProcessing
    }

    private let ocrService: ReceiptOCRServicing
    private let apiKeyStore: APIKeyStoring
    private let deepSeekReceiptParser: DeepSeekReceiptParsing
    private let receiptItemNamesTranslator: ReceiptItemNamesTranslating

    init(
        selectedCurrency: Currency = UserDefaultsAppSettingsStore().loadDefaultCurrency(),
        ocrService: ReceiptOCRServicing = MLKitReceiptOCRService(),
        apiKeyStore: APIKeyStoring = KeychainAPIKeyStore(),
        deepSeekReceiptParser: @escaping DeepSeekReceiptParsing = { apiKey, layout, currency in
            try await DeepSeekReceiptParser(apiKey: apiKey).parse(layout: layout, currency: currency)
        },
        receiptItemNamesTranslator: @escaping ReceiptItemNamesTranslating = { apiKey, receipt in
            await ReceiptItemTranslationService(
                translator: DeepSeekReceiptItemTranslator(apiKey: apiKey),
                cache: UserDefaultsReceiptItemTranslationCache()
            ).translatingItemNames(in: receipt)
        }
    ) {
        self.selectedCurrency = selectedCurrency
        self.ocrService = ocrService
        self.apiKeyStore = apiKeyStore
        self.deepSeekReceiptParser = deepSeekReceiptParser
        self.receiptItemNamesTranslator = receiptItemNamesTranslator
    }

    func process(image: UIImage) async {
        // Keeps the parse request alive for ~30s if the user briefly switches
        // away; without this iOS suspends the app and kills the connection.
        let backgroundKeeper = BackgroundTaskKeeper(name: "receipt-parse")
        isProcessing = true
        processingStatusText = "正在识别小票文字…"
        processingStage = .ocr
        errorMessage = nil
        parsedReceipt = nil
        pendingOCRLayout = nil
        lastOCRLayout = nil
        defer {
            isProcessing = false
            processingStatusText = nil
            processingStage = nil
            backgroundKeeper.end()
        }

        let layout: OCRLayout
        do {
            layout = try await ocrService.recognizeReceipt(in: image)
        } catch {
            errorMessage = "识别失败，请重试或手动录入"
            return
        }

        pendingOCRLayout = layout
        lastOCRLayout = layout
        await parse(layout: layout)
    }

    func retryParse() async {
        guard let layout = pendingOCRLayout, !isProcessing else { return }
        let backgroundKeeper = BackgroundTaskKeeper(name: "receipt-parse-retry")
        isProcessing = true
        errorMessage = nil
        defer {
            isProcessing = false
            processingStatusText = nil
            processingStage = nil
            backgroundKeeper.end()
        }

        await parse(layout: layout)
    }

    func resetAfterReceiptSaved() {
        isProcessing = false
        parsedReceipt = nil
        errorMessage = nil
        pendingOCRLayout = nil
        lastOCRLayout = nil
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
            processingStatusText = "正在解析项目和金额…"
            processingStage = .parsing
            let receipt = try await deepSeekReceiptParser(apiKey, layout, selectedCurrency)
            processingStatusText = "正在翻译商品名…"
            processingStage = .translating
            parsedReceipt = await receiptItemNamesTranslator(apiKey, receipt)
            pendingOCRLayout = nil
        } catch {
            errorMessage = Self.parseFailureMessage(for: error)
            return
        }
    }

    private static func parseFailureMessage(for error: Error) -> String {
        if let parserError = error as? DeepSeekReceiptParserError {
            switch parserError {
            case .invalidStatusCode(401), .invalidStatusCode(403):
                return "API Key 无效或已过期，请到设置中检查。OCR 结果已保留，可重试"
            case .invalidStatusCode(402), .invalidStatusCode(429):
                return "DeepSeek 额度不足或请求过于频繁，请稍后重试。OCR 结果已保留"
            case let .invalidStatusCode(code) where code >= 500:
                return "DeepSeek 服务暂时不可用（\(code)），请稍后重试。OCR 结果已保留"
            case let .invalidStatusCode(code):
                return "DeepSeek 拒绝了请求（状态码 \(code)）。OCR 结果已保留，可重试"
            case .missingContent:
                return "DeepSeek 返回了空结果，请重试。OCR 结果已保留"
            }
        }
        if error is DecodingError {
            return "DeepSeek 返回的内容格式无法解析，请重试。OCR 结果已保留"
        }
        if error is CancellationError {
            return "解析被中断，请重试。OCR 结果已保留"
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "DeepSeek 请求超时，请稍后重试。OCR 结果已保留"
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "网络连接不可用，请检查网络后重试。OCR 结果已保留"
            default:
                return "网络错误（\(urlError.code.rawValue)）：\(urlError.localizedDescription)。OCR 结果已保留，可重试"
            }
        }
        return "DeepSeek 解析失败：\(error.localizedDescription)。OCR 结果已保留，可重试"
    }

    /// Holds a UIKit background task assertion so an in-flight parse survives
    /// the user briefly leaving the app (iOS grants roughly 30 seconds).
    @MainActor
    private final class BackgroundTaskKeeper {
        private var taskId: UIBackgroundTaskIdentifier = .invalid

        init(name: String) {
            taskId = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
                self?.end()
            }
        }

        func end() {
            guard taskId != .invalid else { return }
            UIApplication.shared.endBackgroundTask(taskId)
            taskId = .invalid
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
