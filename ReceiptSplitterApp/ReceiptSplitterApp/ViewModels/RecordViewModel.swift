import Observation
import ReceiptSplitterCore
import UIKit

typealias DeepSeekReceiptParsing = (String, OCRLayout, Currency) async throws -> ParsedReceipt
typealias DeepSeekReceiptVisionCorrecting = @Sendable (
    String,
    OCRLayout,
    Currency,
    ParsedReceipt,
    Data
) async throws -> ParsedReceipt
typealias ReceiptItemNamesTranslating = (String, ParsedReceipt) async -> ParsedReceipt
/// 本地分类（同步、免费、可离线）。命中就不必起任何网络任务。
typealias ReceiptCategoryLocalResolving = @Sendable (ParsedReceipt, [String]) -> ReceiptCategoryGuess?
/// 兜底的模型分类。必须是 @Sendable：它要被送进一个脱离 MainActor 的子任务。
typealias ReceiptCategoryRemoteResolving = @Sendable (String, ParsedReceipt) async -> ReceiptCategory?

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
    /// Retained only while text parsing can still be retried. Vision fallback
    /// needs the original pixels; OCR geometry alone cannot recover a glyph.
    private var pendingReceiptImage: UIImage?
    private var desktopImage: UIImage?
    private(set) var desktopTicket: FishTicket?
    private(set) var revisedSavedTicket: FishTicket?
    private(set) var receiptIdentity: UUID?
    private(set) var desktopNotice: String?
    var canUsePhoneInstead: Bool { desktopImage != nil && !isProcessing && parsedReceipt == nil }
    private let desktopClient: () -> (any FishReceiptComputing)?
    /// Last recognized layout, kept alive past a successful parse so the review
    /// screen can export the raw OCR for debugging (pendingOCRLayout is cleared
    /// once parsing succeeds). Reset on a new capture / after a receipt is saved.
    private(set) var lastOCRLayout: OCRLayout?
    /// 这张拍得够不够读。识别之后立刻算，因为这时才知道字有多大——
    /// 拍摄时看不出来，解析完再说就晚了（用户已经在对着一堆错值了）。
    private(set) var captureAdvice: String?
    /// 上一次识别的几何矫正结果，只喂给调试导出。
    private(set) var lastOCRDiagnostics: ReceiptOCRDiagnostics?

    var canRetryParse: Bool {
        pendingOCRLayout != nil && parsedReceipt == nil && !isProcessing
    }

    private let ocrService: ReceiptOCRServicing
    private let apiKeyStore: APIKeyStoring
    private let deepSeekReceiptParser: DeepSeekReceiptParsing
    private let deepSeekReceiptVisionCorrector: DeepSeekReceiptVisionCorrecting
    private let receiptItemNamesTranslator: ReceiptItemNamesTranslating
    private let localCategoryResolver: ReceiptCategoryLocalResolving
    private let remoteCategoryResolver: ReceiptCategoryRemoteResolving

    init(
        selectedCurrency: Currency = UserDefaultsAppSettingsStore().loadDefaultCurrency(),
        desktopClient: @escaping () -> (any FishReceiptComputing)? = { FishReceiptClient.configured() },
        ocrService: ReceiptOCRServicing = MLKitReceiptOCRService(),
        apiKeyStore: APIKeyStoring = KeychainAPIKeyStore(),
        deepSeekReceiptParser: @escaping DeepSeekReceiptParsing = { apiKey, layout, currency in
            try await DeepSeekReceiptParser(apiKey: apiKey).parse(layout: layout, currency: currency)
        },
        deepSeekReceiptVisionCorrector: @escaping DeepSeekReceiptVisionCorrecting = { apiKey, layout, currency, receipt, jpegData in
            try await DeepSeekReceiptParser(apiKey: apiKey).correctUsingVision(
                layout: layout,
                currency: currency,
                previousReceipt: receipt,
                jpegData: jpegData
            )
        },
        receiptItemNamesTranslator: @escaping ReceiptItemNamesTranslating = { apiKey, receipt in
            await ReceiptItemTranslationService(
                translator: DeepSeekReceiptItemTranslator(apiKey: apiKey),
                cache: UserDefaultsReceiptItemTranslationCache()
            ).translatingItemNames(in: receipt)
        },
        localCategoryResolver: @escaping ReceiptCategoryLocalResolving = { receipt, ocrTextLines in
            ReceiptCategoryResolver(
                classifier: DeepSeekReceiptCategoryClassifier(apiKey: ""),
                memory: UserDefaultsMerchantCategoryMemory()
            ).localCategory(for: receipt, ocrTextLines: ocrTextLines)
        },
        remoteCategoryResolver: @escaping ReceiptCategoryRemoteResolving = { apiKey, receipt in
            await ReceiptCategoryResolver(
                classifier: DeepSeekReceiptCategoryClassifier(apiKey: apiKey),
                memory: UserDefaultsMerchantCategoryMemory()
            ).remoteCategory(for: receipt)
        }
    ) {
        self.selectedCurrency = selectedCurrency
        self.desktopClient = desktopClient
        self.ocrService = ocrService
        self.apiKeyStore = apiKeyStore
        self.deepSeekReceiptParser = deepSeekReceiptParser
        self.deepSeekReceiptVisionCorrector = deepSeekReceiptVisionCorrector
        self.receiptItemNamesTranslator = receiptItemNamesTranslator
        self.localCategoryResolver = localCategoryResolver
        self.remoteCategoryResolver = remoteCategoryResolver
    }

    func process(image: UIImage, preferDesktop: Bool = true) async {
        // 上一张还在识别时再拍一张，两条流程会交叉写同一批状态：A 的解析结果配上
        // B 的 OCR 版式，最后谁后写谁赢。直接挡住重入。
        guard !isProcessing else { return }
        // Keeps the parse request alive for ~30s if the user briefly switches
        // away; without this iOS suspends the app and kills the connection.
        let backgroundKeeper = BackgroundTaskKeeper(name: "receipt-parse")
        isProcessing = true
        if preferDesktop { receiptIdentity = nil }
        desktopImage = nil
        desktopNotice = nil
        desktopTicket = nil
        processingStatusText = "正在识别小票文字…"
        processingStage = .ocr
        errorMessage = nil
        parsedReceipt = nil
        pendingOCRLayout = nil
        pendingReceiptImage = nil
        lastOCRLayout = nil
        lastOCRDiagnostics = nil
        defer {
            isProcessing = false
            processingStatusText = nil
            processingStage = nil
            backgroundKeeper.end()
        }

        if preferDesktop, let client = desktopClient() {
            let id = UUID()
            receiptIdentity = id
            processingStatusText = "正在连接鱼的电脑…"
            do {
                try await client.available()
                // Keep the original pixel dimensions. The desktop corrects EXIF orientation.
                guard let data = image.jpegData(compressionQuality: 0.94), data.count <= 20 * 1024 * 1024 else {
                    throw FishReceiptError.invalidDraft
                }
                let ticket = try await client.submit(photo: data, currency: selectedCurrency, id: id)
                desktopImage = image
                if ticket.state == "ready" { try acceptDesktop(ticket) }
                else { desktopNotice = "鱼已收图，识别结果会发到你的微信。校对好后回到这里分账。" }
                return
            } catch {
                if Task.isCancelled { return }
                desktopNotice = "电脑暂不可用，本次使用手机识别。"
                processingStatusText = "正在手机上识别小票文字…"
            }
        }
        let layout: OCRLayout
        do {
            layout = try await ocrService.recognizeReceipt(in: image)
        } catch {
            errorMessage = "识别失败，请重试或手动录入"
            return
        }

        pendingOCRLayout = layout
        pendingReceiptImage = image
        lastOCRLayout = layout
        lastOCRDiagnostics = ocrService.lastDiagnostics
        captureAdvice = ReceiptCaptureQuality.evaluate(
            lines: layout.lines,
            imagePixelWidth: Int(image.size.width * image.scale)
        ).advice
        await parse(layout: layout, image: image)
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

        await parse(layout: layout, image: pendingReceiptImage)
    }

    func resetAfterReceiptSaved(persistedRevisions: [UUID: Int] = [:]) {
        if let ticket = desktopTicket, persistedRevisions[ticket.id] == ticket.revision, let client = desktopClient() {
            Task { try? await client.acknowledge(ticket) }
        }
        desktopTicket = nil
        desktopImage = nil
        receiptIdentity = nil
        desktopNotice = nil
        isProcessing = false
        parsedReceipt = nil
        errorMessage = nil
        pendingOCRLayout = nil
        pendingReceiptImage = nil
        lastOCRLayout = nil
        lastOCRDiagnostics = nil
    }

    func reviewPhoneOCRManually() {
        guard canRetryParse, let layout = pendingOCRLayout else { return }
        let lines = OCRRowComposer.composedRows(from: layout.lines)
        let amounts = lines.filter { $0.range(of: #"\d[.,]\d{2}"#, options: .regularExpression) != nil }
        parsedReceipt = ParsedReceipt(merchantName: "", dateISO8601: "", currency: selectedCurrency,
            items: [], taxMinor: 0, tipMinor: 0, discountMinor: 0, totalMinor: 0,
            unassignedAmountLines: amounts)
        parsedReceipt?.rawTextLines = lines
        errorMessage = nil
    }

    func usePhoneInstead() async {
        guard let image = desktopImage else { return }
        await process(image: image, preferDesktop: false)
    }

    private func acceptDesktop(_ ticket: FishTicket) throws {
        guard ticket.state == "ready", let receipt = ticket.receipt,
              ParsedReceiptValidator.validate(receipt).isEmpty else { throw FishReceiptError.invalidDraft }
        desktopTicket = ticket
        receiptIdentity = ticket.id
        desktopNotice = "电脑已完成校对。"
        desktopImage = nil
        pendingOCRLayout = nil
        pendingReceiptImage = nil
        lastOCRLayout = nil
        lastOCRDiagnostics = nil
        parsedReceipt = receipt
    }

    func collectDesktop(savedRevisions: [UUID: Int], quietly: Bool = false) async {
        guard !isProcessing, parsedReceipt == nil, !quietly || pendingOCRLayout == nil else { return }
        guard let client = desktopClient() else {
            if !quietly { desktopNotice = "在微信对鱼说「配对手机」，然后在同一 Wi-Fi 打开 SplitSlip。" }
            return
        }
        isProcessing = true
        defer { isProcessing = false }
        do {
            let ready = try await client.inbox()
            revisedSavedTicket = nil
            for ticket in ready {
                guard let saved = savedRevisions[ticket.id] else { continue }
                if saved == 0 || saved == ticket.revision {
                    try await client.acknowledge(ticket)
                } else if revisedSavedTicket == nil {
                    revisedSavedTicket = ticket
                }
            }
            let pending = ready.filter { savedRevisions[$0.id] == nil }
            guard let next = pending.first(where: { $0.id == receiptIdentity }) ?? (quietly && desktopImage != nil ? nil : pending.first) else {
                if revisedSavedTicket != nil { desktopNotice = "这张小票已入账，鱼后来又修改过。可以在微信对照。" }
                else if !quietly { desktopNotice = "还没有校对完成的小票。" }
                return
            }
            try acceptDesktop(try await client.ticket(next.id))
        } catch { if !quietly { desktopNotice = "未能取回电脑小票，可以稍后重试或用手机录入。" } }
    }

    func keepSavedVersion() async {
        guard let ticket = revisedSavedTicket, let client = desktopClient() else { return }
        do {
            try await client.acknowledge(ticket)
            revisedSavedTicket = nil
            desktopNotice = "已保留手机账本里的版本。"
        } catch { desktopNotice = "电脑版本可能又有更新，请重新收取。" }
    }

    private func parse(layout: OCRLayout, image: UIImage?) async {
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
            var receipt = try await deepSeekReceiptParser(apiKey, layout, selectedCurrency)

            let visionDecision = ReceiptVisionFallbackPolicy.decision(for: receipt, layout: layout)
            if visionDecision.shouldEscalate,
               let image,
               let jpegData = ReceiptVisionImageCompressor.jpegData(from: image) {
                processingStatusText = "正在用照片核对淡墨金额…"
                let correctWithVision = deepSeekReceiptVisionCorrector
                let originalReceipt = receipt
                let currency = selectedCurrency
                receipt = await ReceiptVisionFallbackPolicy.resolving(
                    original: originalReceipt,
                    layout: layout
                ) {
                    try await correctWithVision(apiKey, layout, currency, originalReceipt, jpegData)
                }
            }

            // 分类只影响一个下拉框，不该让任何人多等：本地词表先跑（同步、免费），
            // 落空了才起一个子任务去问模型，然后和翻译并发，墙钟时间取两者较大者。
            // 不新增进度段——它藏在"翻译商品名"这一步里。
            let ocrTextLines = OCRRowComposer.composedRows(from: layout.lines)
            let localGuess = localCategoryResolver(receipt, ocrTextLines)
            // 只有"商家名/版式/用户记忆"这三种判据够硬，可以跳过模型。靠商品名蒙出来的
            // （.itemVote）不算：餐馆菜名几乎都在生鲜词表里，一碗牛肉面会被判成买菜，
            // 而且一旦当成结论就把模型兜底彻底堵死。这种情况照样问，模型有话说就听模型的。
            let isConfidentLocalGuess = localGuess.map { $0.source != .itemVote } ?? false
            let resolveRemotely = remoteCategoryResolver
            let remoteTask: Task<ReceiptCategory?, Never>? = isConfidentLocalGuess
                ? nil
                : Task { await resolveRemotely(apiKey, receipt) }

            processingStatusText = "正在翻译商品名…"
            processingStage = .translating
            var translated = await receiptItemNamesTranslator(apiKey, receipt)
            if isConfidentLocalGuess {
                translated.category = localGuess?.category
            } else if let remoteTask {
                translated.category = await remoteTask.value ?? localGuess?.category
            }
            parsedReceipt = translated
            pendingOCRLayout = nil
            pendingReceiptImage = nil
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
