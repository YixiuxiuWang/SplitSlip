import Foundation
import ReceiptSplitterCore
import UIKit

final class DeepSeekReceiptParser: Sendable {
    private let apiKey: String
    private let transport: TrialPaidTransport
    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    // Receipts longer than the threshold are split into chunks parsed in
    // parallel; wall-clock time then tracks the slowest chunk instead of the
    // whole receipt's serial generation.
    static let chunkThreshold = 24
    static let chunkSize = 12
    private static let chunkContextLines = 2
    // Fast pass runs on flash for latency; the repair pass only fires when
    // validation failed, so it pays for the stronger pro model. Thinking mode
    // is deliberately not used: its reasoning tokens add 30s+ per request.
    private static let fastPassModel = "deepseek-v4-flash"
    private static let repairPassModel = "deepseek-v4-pro"
    // Responses are streamed, so this is an idle timeout between SSE chunks,
    // not a ceiling on total generation time: long receipts can take minutes
    // without ever tripping it as long as tokens keep flowing. 60s leaves room
    // for queueing before the first token under load.
    private static let idleTimeout: TimeInterval = 60

    init(apiKey: String, session: URLSession? = nil) {
        self.apiKey = apiKey
        self.transport = TrialPaidTransport(session: session)
    }

    func makeRequest(layout: OCRLayout, currency: Currency) throws -> URLRequest {
        try makeChatRequest(messages: [
            ["role": "system", "content": ReceiptPromptBuilder.systemPrompt],
            ["role": "user", "content": userPrompt(layout: layout, currency: currency)]
        ], model: Self.fastPassModel)
    }

    func makeRepairRequest(
        layout: OCRLayout,
        currency: Currency,
        previousReceipt: ParsedReceipt,
        issues: [ParsedReceiptValidationIssue]
    ) throws -> URLRequest {
        let rows = OCRRowComposer.composedRows(from: layout.lines)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = ModelReceiptPayload(receipt: previousReceipt, rows: rows)
        let previousJSON = String(data: try encoder.encode(payload), encoding: .utf8) ?? "{}"
        return try makeChatRequest(messages: [
            ["role": "system", "content": ReceiptPromptBuilder.systemPrompt],
            ["role": "user", "content": userPrompt(layout: layout, currency: currency)],
            ["role": "assistant", "content": previousJSON],
            ["role": "user", "content": ReceiptPromptBuilder.repairPrompt(for: issues)]
        ], model: Self.repairPassModel)
    }

    func makeVisionRequest(
        layout: OCRLayout,
        currency: Currency,
        previousReceipt: ParsedReceipt,
        jpegData: Data
    ) throws -> URLRequest {
        let rows = OCRRowComposer.composedRows(from: layout.lines)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let previousPayload = ReceiptVisionCorrectionPayload(receipt: previousReceipt, rows: rows)
        let previousJSON = String(data: try encoder.encode(previousPayload), encoding: .utf8) ?? "{}"
        let bodyData = try DeepSeekReceiptVisionRequestBuilder.bodyData(
            systemPrompt: ReceiptPromptBuilder.systemPrompt,
            ocrPrompt: userPrompt(layout: layout, currency: currency),
            previousJSON: previousJSON,
            correctionPrompt: ReceiptPromptBuilder.visionCorrectionPrompt(
                currency: currency,
                issues: ParsedReceiptValidator.validate(previousReceipt)
            ),
            jpegData: jpegData
        )
        return makeAuthorizedRequest(bodyData: bodyData)
    }

    /// Forced vision correction used by both the automatic fallback and the
    /// DEBUG A/B diagnostic. Callers own fallback selection so a failed vision
    /// request can never erase the already available text-only receipt.
    func correctUsingVision(
        layout: OCRLayout,
        currency: Currency,
        previousReceipt: ParsedReceipt,
        jpegData: Data
    ) async throws -> ParsedReceipt {
        let request = try makeVisionRequest(
            layout: layout,
            currency: currency,
            previousReceipt: previousReceipt,
            jpegData: jpegData
        )
        let content = try await streamedContent(for: request)
        let rows = OCRRowComposer.composedRows(from: layout.lines)
        let payload = try JSONDecoder().decode(ReceiptVisionCorrectionPayload.self, from: Data(content.utf8))
        return normalized(
            payload.parsedReceipt(rows: rows, requestedCurrency: currency),
            rows: rows,
            currency: currency
        )
    }

    func parse(layout: OCRLayout, currency: Currency) async throws -> ParsedReceipt {
        let rows = OCRRowComposer.composedRows(from: layout.lines)
        let receipt: ParsedReceipt
        if rows.count > Self.chunkThreshold {
            receipt = try await parseChunked(rows: rows, layout: layout, currency: currency)
        } else {
            let request = try makeRequest(layout: layout, currency: currency)
            receipt = try await fetchReceipt(for: request, layout: layout, currency: currency)
        }
        let issues = ParsedReceiptValidator.validate(receipt)
        guard !issues.isEmpty else { return receipt }

        guard let repairRequest = try? makeRepairRequest(
                  layout: layout,
                  currency: currency,
                  previousReceipt: receipt,
                  issues: issues
              ),
              let repairedReceipt = try? await fetchReceipt(for: repairRequest, layout: layout, currency: currency) else {
            return receipt
        }

        let repairedIssues = ParsedReceiptValidator.validate(repairedReceipt)
        return repairedIssues.count < issues.count ? repairedReceipt : receipt
    }

    private func parseChunked(rows: [String], layout: OCRLayout, currency: Currency) async throws -> ParsedReceipt {
        let inputKind = ReceiptInputClassifier.classify(layout: layout)
        let ownedRanges = Self.chunkOwnedRanges(totalRows: rows.count, chunkSize: Self.chunkSize)

        let results = await withTaskGroup(of: (Int, Result<ModelReceiptPayload, Error>).self) { group in
            for (index, range) in ownedRanges.enumerated() {
                group.addTask {
                    do {
                        let payload = try await self.fetchChunkPayload(
                            rows: rows,
                            ownedRange: range,
                            currency: currency,
                            inputKind: inputKind
                        )
                        return (index, .success(payload))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var indexed: [(Int, Result<ModelReceiptPayload, Error>)] = []
            for await result in group {
                indexed.append(result)
            }
            return indexed.sorted { $0.0 < $1.0 }.map(\.1)
        }

        // A failed chunk degrades to a local trailing-amount draft of its own
        // lines instead of sinking the whole receipt; the merged result then
        // goes through the normal validation + repair pass. Only bail out when
        // every single chunk failed.
        let failures = results.compactMap { result -> Error? in
            if case let .failure(error) = result { return error }
            return nil
        }
        if failures.count == results.count, let firstError = failures.first {
            throw firstError
        }

        let payloads = zip(ownedRanges, results).map { range, result -> ModelReceiptPayload in
            switch result {
            case let .success(payload):
                return payload
            case .failure:
                return Self.fallbackPayload(rows: rows, ownedRange: range)
            }
        }

        let merged = Self.mergedReceipt(chunks: Array(zip(ownedRanges, payloads)), rows: rows)
        var normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(merged, ocrTextLines: rows)
        normalized = ParsedReceiptNormalizer.applyingPerItemTaxAndCRV(normalized, ocrTextLines: rows)
        // 票面没印小费却报了 tip，多半是「对不上的钱」被塞进了小费桶。
        // 清掉，让总额对不上直接暴露出来，而不是藏在一个看着正常的字段里。
        normalized = PhantomTipRejector.rejectingPhantomTip(normalized, ocrTextLines: rows)
        // 按磅副行只在原始行里存在，一旦这里不配走，克数以后就再也找不回来了。
        normalized = WeightSubLineAttacher.attaching(normalized, ocrTextLines: rows)
        // 原文留后路：以后认出新的副行版式，不用重新扫票就能回头补。
        normalized.rawTextLines = rows
        normalized.currency = currency
        return normalized
    }

    /// Deterministic draft for a chunk the model could not parse: lines with a
    /// trailing positive amount become items, summary/deposit-looking lines go
    /// to unassignedAmountLines where the normalizer and repair pass can sort
    /// them out.
    private static func fallbackPayload(rows: [String], ownedRange: ClosedRange<Int>) -> ModelReceiptPayload {
        var items: [ModelReceiptPayload.Item] = []
        var unassigned: [String] = []
        for line in ownedRange where (1...rows.count).contains(line) {
            let text = rows[line - 1]
            guard hasTrailingAmount(text) else { continue }
            let extracted = ReceiptReviewViewModel.extractAmount(fromLine: text)
            if let amountMinor = extracted.amountMinor, amountMinor > 0, !isSummaryLikeLine(text) {
                items.append(ModelReceiptPayload.Item(
                    name: extracted.name.isEmpty ? text : extracted.name,
                    quantity: 1,
                    amountMinor: amountMinor,
                    line: line,
                    taxable: nil
                ))
            } else {
                unassigned.append(text)
            }
        }
        return ModelReceiptPayload(
            merchantName: "",
            dateISO8601: "",
            currency: .usd,
            items: items,
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 0,
            unassignedAmountLines: unassigned
        )
    }

    /// 模型偶尔给 item 报 0 金额；若它引用的打印行行尾有正金额，则以打印行为准。
    static func resolvedAmountMinor(_ amountMinor: Int, line: Int?, rows: [String]) -> Int {
        guard amountMinor == 0, let line, (1...rows.count).contains(line) else { return amountMinor }
        let extracted = ReceiptReviewViewModel.extractAmount(fromLine: rows[line - 1])
        guard let rowAmount = extracted.amountMinor, rowAmount > 0 else { return amountMinor }
        return rowAmount
    }

    private static func isSummaryLikeLine(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return ["subtotal", "total", "tax", "balance", "change", "cash", "credit", "debit", "visa", "master",
                "redemp", "crv", "deposit", "小计", "合计", "总额", "总计", "税", "找零", "实付"]
            .contains { lowercased.contains($0) }
    }

    private static func hasTrailingAmount(_ text: String) -> Bool {
        text.range(of: #"\d+(\.\d{1,2})?\s*-?\s*$"#, options: .regularExpression) != nil
    }

    private func fetchChunkPayload(
        rows: [String],
        ownedRange: ClosedRange<Int>,
        currency: Currency,
        inputKind: ReceiptInputKind
    ) async throws -> ModelReceiptPayload {
        func attempt() async throws -> ModelReceiptPayload {
            let request = try makeChunkRequest(rows: rows, ownedRange: ownedRange, currency: currency, inputKind: inputKind)
            let content = try await streamedContent(for: request)
            return try JSONDecoder().decode(ModelReceiptPayload.self, from: Data(content.utf8))
        }

        do {
            return try await attempt()
        } catch {
            return try await attempt()
        }
    }

    func makeChunkRequest(
        rows: [String],
        ownedRange: ClosedRange<Int>,
        currency: Currency,
        inputKind: ReceiptInputKind
    ) throws -> URLRequest {
        let contextStart = max(1, ownedRange.lowerBound - Self.chunkContextLines)
        let contextEnd = min(rows.count, ownedRange.upperBound + Self.chunkContextLines)
        let numberedLines = (contextStart...contextEnd)
            .map { "\($0)| \(rows[$0 - 1])" }
            .joined(separator: "\n")
        return try makeChatRequest(messages: [
            ["role": "system", "content": ReceiptPromptBuilder.systemPrompt],
            ["role": "user", "content": ReceiptPromptBuilder.chunkUserPrompt(
                numberedLines: numberedLines,
                ownedRange: ownedRange,
                currency: currency,
                inputKind: inputKind
            )]
        ], model: Self.fastPassModel)
    }

    static func chunkOwnedRanges(totalRows: Int, chunkSize: Int) -> [ClosedRange<Int>] {
        guard totalRows > 0, chunkSize > 0 else { return [] }
        var ranges: [ClosedRange<Int>] = []
        var start = 1
        while start <= totalRows {
            let end = min(totalRows, start + chunkSize - 1)
            ranges.append(start...end)
            start = end + 1
        }
        return ranges
    }

    private func userPrompt(layout: OCRLayout, currency: Currency) -> String {
        let numberedRows = OCRRowComposer.composedRows(from: layout.lines)
            .enumerated()
            .map { "\($0.offset + 1)| \($0.element)" }
        return ReceiptPromptBuilder.userPrompt(
            layoutText: numberedRows.joined(separator: "\n"),
            currency: currency,
            inputKind: ReceiptInputClassifier.classify(layout: layout)
        )
    }

    private func makeChatRequest(messages: [[String: String]], model: String) throws -> URLRequest {
        // v4 系列默认开启思考模式；不显式关闭的话，长收据的推理 token 会吃光
        // max_tokens 预算，导致正文为空（"返回了空结果"）。
        let body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "max_tokens": 8192,
            "stream": true,
            "thinking": ["type": "disabled"],
            "response_format": ["type": "json_object"],
            "messages": messages
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        return makeAuthorizedRequest(bodyData: bodyData)
    }

    private func makeAuthorizedRequest(bodyData: Data) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.idleTimeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData
        return request
    }

    private func streamedContent(for request: URLRequest) async throws -> String {
        let (bytes, response) = try await transport.bytes(for: request)
        if let httpResponse = response as? HTTPURLResponse, !(200..<300).contains(httpResponse.statusCode) {
            throw DeepSeekReceiptParserError.invalidStatusCode(httpResponse.statusCode)
        }

        var content = ""
        var sawSSELine = false
        var rawBody = ""
        for try await line in bytes.lines {
            if line.hasPrefix("data:") {
                sawSSELine = true
                let payload = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let chunk = try? JSONDecoder().decode(StreamChunk.self, from: Data(payload.utf8)),
                      let delta = chunk.choices.first?.text else { continue }
                content += delta
            } else if !sawSSELine {
                rawBody += line + "\n"
            }
        }

        // Some gateways ignore "stream": true and return a plain completion
        // body; fall back to parsing it as a non-streaming response.
        if content.isEmpty, !rawBody.isEmpty,
           let completion = try? JSONDecoder().decode(NonStreamCompletion.self, from: Data(rawBody.utf8)),
           let messageContent = completion.choices.first?.message.content {
            content = messageContent
        }

        guard !content.isEmpty else {
            throw DeepSeekReceiptParserError.missingContent
        }
        return content
    }

    /// Merges chunk results: items are kept only by the chunk that owns their
    /// line (context lines are someone else's responsibility), inline charges
    /// (CRV deposits, instant savings) sum across chunks, and total delegates
    /// conflicting footer copies to Core's printed-label selector.
    private static func mergedReceipt(chunks: [(ClosedRange<Int>, ModelReceiptPayload)], rows: [String]) -> ParsedReceipt {
        var merchantName = ""
        var dateISO8601 = ""
        var taxMinor = 0
        var tipMinor = 0
        var discountMinor = 0
        var unassignedAmountLines: [String] = []
        var taxRateBasisPoints: Int?
        var taxableBaseMinor: Int?
        var orderedItems: [(line: Int?, order: Int, item: ParsedReceiptItem)] = []
        var keylessItemKeys = Set<String>()
        var seenLines = Set<Int>()

        let totalDecision = ReceiptTotalSelector.select(
            composedRows: rows,
            candidates: chunks.map {
                ReceiptTotalSelector.Candidate(valueMinor: $0.1.totalMinor, ownedRowRange: $0.0)
            }
        )
        // An unresolved conflict remains 0 so validation/repair exposes it; do
        // not replace uncertainty with an arbitrary numeric winner.
        let totalMinor = totalDecision.selectedValueMinor ?? 0

        for (range, payload) in chunks {
            if merchantName.isEmpty {
                merchantName = payload.merchantName
            }
            if dateISO8601.isEmpty {
                dateISO8601 = payload.dateISO8601
            }
            // Tax is normally printed once and has no card-footer duplicate.
            // Keep its existing non-zero merge until a conflicting-tax fixture
            // gives us evidence for a safer policy.
            taxMinor = max(taxMinor, payload.taxMinor)
            tipMinor += payload.tipMinor
            discountMinor += payload.discountMinor
            unassignedAmountLines.append(contentsOf: payload.unassignedAmountLines ?? [])
            taxRateBasisPoints = taxRateBasisPoints ?? payload.taxRateBasisPoints
            taxableBaseMinor = taxableBaseMinor ?? payload.taxableBaseMinor

            for item in payload.items {
                if let line = item.line {
                    guard range.contains(line) else { continue }
                    // 同一打印行只能产生一个 item，重复引用视为模型幻觉
                    guard seenLines.insert(line).inserted else { continue }
                    let sourceLine = (1...rows.count).contains(line) ? rows[line - 1] : item.name
                    orderedItems.append((line, orderedItems.count, ParsedReceiptItem(
                        name: item.name,
                        quantity: item.quantity,
                        amountMinor: Self.resolvedAmountMinor(item.amountMinor, line: line, rows: rows),
                        sourceLine: sourceLine,
                        isTaxable: item.taxable ?? false
                    )))
                } else {
                    let key = "\(item.name)#\(item.amountMinor)"
                    guard keylessItemKeys.insert(key).inserted else { continue }
                    orderedItems.append((nil, orderedItems.count, ParsedReceiptItem(
                        name: item.name,
                        quantity: item.quantity,
                        amountMinor: item.amountMinor,
                        sourceLine: item.name,
                        isTaxable: item.taxable ?? false
                    )))
                }
            }
        }

        let items = orderedItems
            .sorted { lhs, rhs in
                let lhsLine = lhs.line ?? Int.max
                let rhsLine = rhs.line ?? Int.max
                if lhsLine != rhsLine { return lhsLine < rhsLine }
                return lhs.order < rhs.order
            }
            .map(\.item)

        return ParsedReceipt(
            merchantName: merchantName,
            dateISO8601: dateISO8601,
            currency: .usd,
            items: items,
            taxMinor: taxMinor,
            tipMinor: tipMinor,
            discountMinor: discountMinor,
            totalMinor: totalMinor,
            unassignedAmountLines: unassignedAmountLines,
            taxRateBasisPoints: taxRateBasisPoints,
            taxableBaseMinor: taxableBaseMinor
        )
    }

    private func fetchReceipt(for request: URLRequest, layout: OCRLayout, currency: Currency) async throws -> ParsedReceipt {
        let content = try await streamedContent(for: request)
        let rows = OCRRowComposer.composedRows(from: layout.lines)
        let payload = try JSONDecoder().decode(ModelReceiptPayload.self, from: Data(content.utf8))
        return normalized(payload.parsedReceipt(rows: rows), rows: rows, currency: currency)
    }

    private func normalized(_ receipt: ParsedReceipt, rows: [String], currency: Currency) -> ParsedReceipt {
        var normalized = ParsedReceiptNormalizer.applyReceiptLevelDiscountCandidates(
            receipt,
            ocrTextLines: rows
        )
        normalized = ParsedReceiptNormalizer.applyingPerItemTaxAndCRV(normalized, ocrTextLines: rows)
        // 票面没印小费却报了 tip，多半是「对不上的钱」被塞进了小费桶。
        // 清掉，让总额对不上直接暴露出来，而不是藏在一个看着正常的字段里。
        normalized = PhantomTipRejector.rejectingPhantomTip(normalized, ocrTextLines: rows)
        // 按磅副行只在原始行里存在，一旦这里不配走，克数以后就再也找不回来了。
        normalized = WeightSubLineAttacher.attaching(normalized, ocrTextLines: rows)
        // 原文留后路：以后认出新的副行版式，不用重新扫票就能回头补。
        normalized.rawTextLines = rows
        normalized.currency = currency
        return normalized
    }
}

enum ReceiptVisionImageCompressor {
    /// The API's `original` detail mode still normalizes large images to about
    /// 800×800 total pixels before inference. A 2400 px client-side cap keeps
    /// the upload far below a 24.5 MP camera original while leaving the service,
    /// rather than an aggressive local resize, in control of the final sample.
    static let maximumLongEdge: CGFloat = 2400
    static let jpegQuality: CGFloat = 0.84

    static func jpegData(from image: UIImage) -> Data? {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        let sourceLongEdge = max(sourceSize.width, sourceSize.height)
        let scale = min(1, maximumLongEdge / sourceLongEdge)
        let targetSize = CGSize(
            width: max(1, (sourceSize.width * scale).rounded()),
            height: max(1, (sourceSize.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { context in
            UIColor.white.setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered.jpegData(compressionQuality: jpegQuality)
    }
}

/// The wire schema the model produces. Items reference receipt lines by their
/// 1-based number instead of echoing the line text, roughly halving the output
/// tokens; the app fills sourceLine back in from the composed OCR rows.
/// Decoding is lenient: missing or mistyped fields fall back to defaults so a
/// sloppy model response degrades into validation issues instead of a hard
/// decode failure.
private struct ModelReceiptPayload: Codable, Sendable {
    let merchantName: String
    let dateISO8601: String
    let currency: Currency
    let items: [Item]
    let taxMinor: Int
    let tipMinor: Int
    let discountMinor: Int
    let totalMinor: Int
    let unassignedAmountLines: [String]?
    let taxRateBasisPoints: Int?
    let taxableBaseMinor: Int?

    enum CodingKeys: String, CodingKey {
        case merchantName, dateISO8601, currency, items, taxMinor, tipMinor, discountMinor, totalMinor, unassignedAmountLines, taxRateBasisPoints, taxableBaseMinor
    }

    struct Item: Codable, Sendable {
        let name: String
        let quantity: Decimal
        let amountMinor: Int
        let line: Int?
        /// Whether the line carries a "taxable" tax flag (T/X/A-taxable vs food F).
        let taxable: Bool?

        enum CodingKeys: String, CodingKey {
            case name, quantity, amountMinor, line, taxable
        }
    }

    init(
        merchantName: String,
        dateISO8601: String,
        currency: Currency,
        items: [Item],
        taxMinor: Int,
        tipMinor: Int,
        discountMinor: Int,
        totalMinor: Int,
        unassignedAmountLines: [String]?,
        taxRateBasisPoints: Int? = nil,
        taxableBaseMinor: Int? = nil
    ) {
        self.merchantName = merchantName
        self.dateISO8601 = dateISO8601
        self.currency = currency
        self.items = items
        self.taxMinor = taxMinor
        self.tipMinor = tipMinor
        self.discountMinor = discountMinor
        self.totalMinor = totalMinor
        self.unassignedAmountLines = unassignedAmountLines
        self.taxRateBasisPoints = taxRateBasisPoints
        self.taxableBaseMinor = taxableBaseMinor
    }

    init(receipt: ParsedReceipt, rows: [String]) {
        merchantName = receipt.merchantName
        dateISO8601 = receipt.dateISO8601
        currency = receipt.currency
        items = receipt.items.map { item in
            Item(
                name: item.name,
                quantity: item.quantity,
                amountMinor: item.amountMinor,
                line: rows.firstIndex(of: item.sourceLine).map { $0 + 1 },
                taxable: item.isTaxable
            )
        }
        taxMinor = receipt.taxMinor
        tipMinor = receipt.tipMinor
        discountMinor = receipt.discountMinor
        totalMinor = receipt.totalMinor
        unassignedAmountLines = receipt.unassignedAmountLines
        taxRateBasisPoints = receipt.taxRateBasisPoints
        taxableBaseMinor = receipt.taxableBaseMinor
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        merchantName = (try? container.decode(String.self, forKey: .merchantName)) ?? ""
        dateISO8601 = (try? container.decode(String.self, forKey: .dateISO8601)) ?? ""
        currency = (try? container.decode(Currency.self, forKey: .currency)) ?? .usd
        items = (try? container.decode([Item].self, forKey: .items)) ?? []
        taxMinor = Self.lenientInt(container, .taxMinor)
        tipMinor = Self.lenientInt(container, .tipMinor)
        discountMinor = Self.lenientInt(container, .discountMinor)
        totalMinor = Self.lenientInt(container, .totalMinor)
        unassignedAmountLines = try? container.decode([String].self, forKey: .unassignedAmountLines)
        taxRateBasisPoints = try? container.decode(Int.self, forKey: .taxRateBasisPoints)
        taxableBaseMinor = try? container.decode(Int.self, forKey: .taxableBaseMinor)
    }

    private static func lenientInt(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Int {
        if let value = try? container.decode(Int.self, forKey: key) {
            return value
        }
        if let value = try? container.decode(Double.self, forKey: key) {
            return Int(value.rounded())
        }
        if let text = try? container.decode(String.self, forKey: key), let value = Int(text) {
            return value
        }
        return 0
    }

    func parsedReceipt(rows: [String]) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: merchantName,
            dateISO8601: dateISO8601,
            currency: currency,
            items: items.map { item in
                let sourceLine: String
                if let line = item.line, (1...rows.count).contains(line) {
                    sourceLine = rows[line - 1]
                } else {
                    sourceLine = item.name
                }
                return ParsedReceiptItem(
                    name: item.name,
                    quantity: item.quantity,
                    amountMinor: DeepSeekReceiptParser.resolvedAmountMinor(item.amountMinor, line: item.line, rows: rows),
                    sourceLine: sourceLine,
                    isTaxable: item.taxable ?? false
                )
            },
            taxMinor: taxMinor,
            tipMinor: tipMinor,
            discountMinor: discountMinor,
            totalMinor: totalMinor,
            unassignedAmountLines: unassignedAmountLines ?? [],
            taxRateBasisPoints: taxRateBasisPoints,
            taxableBaseMinor: taxableBaseMinor
        )
    }
}

extension ModelReceiptPayload.Item {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? container.decode(String.self, forKey: .name)) ?? ""
        taxable = try? container.decode(Bool.self, forKey: .taxable)

        if let decimal = try? container.decode(Decimal.self, forKey: .quantity) {
            quantity = decimal
        } else if let text = try? container.decode(String.self, forKey: .quantity), let decimal = Decimal(string: text) {
            quantity = decimal
        } else {
            quantity = 1
        }

        if let value = try? container.decode(Int.self, forKey: .amountMinor) {
            amountMinor = value
        } else if let value = try? container.decode(Double.self, forKey: .amountMinor) {
            amountMinor = Int(value.rounded())
        } else if let text = try? container.decode(String.self, forKey: .amountMinor), let value = Int(text) {
            amountMinor = value
        } else {
            amountMinor = 0
        }

        if let value = try? container.decode(Int.self, forKey: .line) {
            line = value
        } else if let text = try? container.decode(String.self, forKey: .line), let value = Int(text) {
            line = value
        } else {
            line = nil
        }
    }
}

enum DeepSeekReceiptParserError: Error, Equatable {
    case invalidStatusCode(Int)
    case missingContent
}

private struct StreamChunk: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let delta: Delta?
        let message: Delta?

        var text: String? {
            delta?.content ?? message?.content
        }
    }

    struct Delta: Decodable {
        let content: String?
    }
}

private struct NonStreamCompletion: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String?
    }
}

enum ReceiptInputKind: Equatable {
    case onlineOrder
    case physicalReceipt
    case generic
}

enum ReceiptInputClassifier {
    static func classify(layout: OCRLayout) -> ReceiptInputKind {
        let text = layout.lines
            .map(\.text)
            .joined(separator: "\n")
            .lowercased()

        let onlineScore = score(text, phrases: [
            ("order summary", 5),
            ("order #", 4),
            ("item(s) subtotal", 5),
            ("shipping & handling", 3),
            ("estimated tax", 4),
            ("grand total", 3),
            ("sold by", 3),
            ("track package", 3),
            ("buy it again", 2),
            ("cancel items", 2)
        ])

        let physicalScore = score(text, phrases: [
            ("promotion", 4),
            ("you saved", 4),
            ("saving grand total", 4),
            ("savings total", 4),
            ("item store coupon", 4),
            ("college student", 3),
            ("subtotal", 2),
            ("debit card", 2),
            ("auth code", 2),
            ("points start", 2),
            ("points given", 2),
            ("customer:", 2)
        ])

        if onlineScore >= 5, onlineScore >= physicalScore + 2 {
            return .onlineOrder
        }
        if physicalScore >= 4, physicalScore >= onlineScore {
            return .physicalReceipt
        }
        return .generic
    }

    private static func score(_ text: String, phrases: [(String, Int)]) -> Int {
        phrases.reduce(0) { total, phrase in
            text.contains(phrase.0) ? total + phrase.1 : total
        }
    }
}

enum ReceiptPromptBuilder {
    // Static across all requests so the DeepSeek prefix cache can reuse it;
    // anything request-specific belongs in the user prompt.
    static let systemPrompt = """
    You convert receipt OCR text layout into exact structured receipt JSON. Do not calculate split balances.
    \(schema)
    \(sharedInstructions)
    """

    static func userPrompt(layoutText: String, currency: Currency, inputKind: ReceiptInputKind) -> String {
        [
            header(currency: currency, inputKind: inputKind),
            modeInstructions(for: inputKind),
            "Receipt lines in reading order:\n\(layoutText)"
        ].joined(separator: "\n")
    }

    static func chunkUserPrompt(
        numberedLines: String,
        ownedRange: ClosedRange<Int>,
        currency: Currency,
        inputKind: ReceiptInputKind
    ) -> String {
        """
        Parse this receipt section into strict JSON matching the ParsedReceipt contract. Currency: \(currency.rawValue).
        Parsing mode: \(modeName(for: inputKind)).
        This is part of a longer receipt and line numbers are global. Only account for lines \(ownedRange.lowerBound) through \(ownedRange.upperBound); any other lines shown are context only — do not create items from them and do not add their amounts anywhere.
        For taxMinor, tipMinor, discountMinor, and totalMinor, report only amounts printed inside lines \(ownedRange.lowerBound)–\(ownedRange.upperBound); use 0 when not present there. Fill merchantName and dateISO8601 only if they are visible inside your lines, otherwise use "".
        The totals equation applies to the whole receipt, not to this section; do not force it to balance here.
        \(modeInstructions(for: inputKind))
        Receipt lines in reading order:
        \(numberedLines)
        """
    }

    static func repairPrompt(for issues: [ParsedReceiptValidationIssue]) -> String {
        let issueLines = issues.map { "- \(description(for: $0))" }.joined(separator: "\n")
        return """
        The JSON object you returned has these problems:
        \(issueLines)
        Return the complete corrected JSON object with the same shape. Fix the problems by reassigning amounts already present in the OCR layout; do not invent amounts that are not in the OCR text.
        """
    }

    static func visionCorrectionPrompt(
        currency: Currency,
        issues: [ParsedReceiptValidationIssue]
    ) -> String {
        let issueText = issues.isEmpty
            ? "The local suspect-amount detector found character-level OCR evidence even though the arithmetic may balance."
            : issues.map { "- \(description(for: $0))" }.joined(separator: "\n")
        return """
        Correct the previous JSON by reading the attached receipt photograph. Currency must remain \(currency.rawValue).
        The photograph is the source of truth for faint or missing characters; the OCR rows and previous JSON are hints that preserve reliable structure and reduce rework.
        Current reasons for escalation:
        \(issueText)
        Pay special attention to decimal points and single-character confusions in prices (for example 390 versus 3.00, 609 versus 6.00, and 693 versus 6.98), promotion notation such as 2/$3.00, and merchandise rows omitted entirely by OCR.
        Keep fields that the photograph confirms, correct wrong amounts and names, and add an item only when its merchandise row is visibly present in the photograph. Never invent a value merely to balance the equation.
        Return the complete JSON object with the same shape as before. Use the matching 1-based OCR line number when one exists; use null for line when the photograph reveals a merchandise row absent from OCR. The final numbers must match the printed total.
        """
    }

    private static func description(for issue: ParsedReceiptValidationIssue) -> String {
        switch issue {
        case .emptyItems:
            return "items is empty; extract the merchandise lines as items."
        case let .totalMismatch(expectedMinor, actualMinor):
            return "items + tax + tip - discount = \(expectedMinor) but totalMinor is \(actualMinor); these must be equal."
        case let .negativeAmount(field):
            return "\(field) is negative; every *Minor field must be a non-negative integer."
        case let .nonPositiveQuantity(itemName):
            return "item \"\(itemName)\" has a non-positive quantity; quantity must be greater than zero."
        }
    }

    private static func header(currency: Currency, inputKind: ReceiptInputKind) -> String {
        """
        Parse this receipt OCR layout into strict JSON matching the ParsedReceipt contract. Currency: \(currency.rawValue).
        Parsing mode: \(modeName(for: inputKind)).
        """
    }

    private static let schema = """
    Return exactly one JSON object with this shape:
    {
      "merchantName": String,
      "dateISO8601": String,
      "currency": "USD" | "RMB",
      "items": [{ "name": String, "quantity": Number, "amountMinor": Int, "line": Int, "taxable": Bool }],
      "taxMinor": Int,
      "tipMinor": Int,
      "discountMinor": Int,
      "totalMinor": Int,
      "taxRateBasisPoints": Int,
      "taxableBaseMinor": Int,
      "unassignedAmountLines": [String]
    }
    """

    private static let sharedInstructions = """
    All *Minor fields are integer minor units, such as cents or fen, with no decimals. Do not calculate split balances.
    currency must be exactly the currency stated in the user message.
    dateISO8601 must be exactly YYYY-MM-DD. If the receipt shows no date, use an empty string; never invent a date.
    item.amountMinor is the total amount of that line with quantity already multiplied in, not the unit price.
    A pack size printed inside the product name ("JAPAN NOODLE 25.39 OZ", "MILK 1 GAL", "CHIPS 16 OZ") is never the price. On faint thermal receipts the printed price is sometimes unreadable and the size is the only number left on the line; in that case set amountMinor to 0 rather than using the size, so the user is asked to fill it in.
    item.name is the product name cleaned of prices, quantities, and tax flag markers. item.line is the number of the receipt line the item came from, exactly as numbered in the user message ("N| ..."); reference the line by number only and never echo the line text back.
    Create exactly one item per printed merchandise line: never duplicate a line that is printed once, and keep repeated identical printed lines as separate items.
    Return receipt-level discounts as a positive integer in discountMinor. Do not add coupon or discount lines to items.
    If tax appears, put it in taxMinor.
    item.taxable is true when the line carries a tax flag marking it taxable (e.g. a "T", "X", or taxable "A" code printed after the price), and false for tax-exempt food lines (e.g. an "F" flag) or when no flag is shown. Read only the printed flag; never guess taxability from the product name.
    taxRateBasisPoints is the printed sales-tax rate in basis points (e.g. "SALES TAX 10.50%" → 1050); use 0 when no rate is printed.
    taxableBaseMinor is the printed taxable subtotal — the base the sales tax was computed on — when the receipt prints it; use 0 otherwise.
    Container deposits printed as their own line (CRV, CA REDEMP VA, bottle/container deposit) are a normal item with taxable=false — keep them in items with their printed amount; never put them in tipMinor or discountMinor.
    If tip or service charge appears, put those values in tipMinor.
    The returned numbers must satisfy items + tax + tip - discount = total. If an OCR line looks monetary but cannot be assigned, keep it in unassignedAmountLines. For example, a standalone "You Saved: $3.50" summary or a stray "$2.99" with no label belongs in unassignedAmountLines; lines already counted in items or the summary fields do not.
    """

    private static func modeInstructions(for inputKind: ReceiptInputKind) -> String {
        switch inputKind {
        case .onlineOrder:
            return onlineOrderInstructions
        case .physicalReceipt:
            return physicalReceiptInstructions
        case .generic:
            return """
            Apply whichever of the following rules match the receipt content.
            \(physicalReceiptInstructions)
            \(onlineOrderInstructions)
            """
        }
    }

    private static let physicalReceiptInstructions = """
    Physical receipt rules:
    Treat coupon, coupons, discount, discounts, promotion, promo, reward, rewards, offer, off, dollars off, percent off, student discount, student off, college student off, 优惠券, 优惠, 折扣, 满减, 立减, and 会员折扣 as receipt-level discounts unless the OCR text clearly attaches the discount to a single item.
    Do not put informational savings summaries such as SAVINGS TOTAL, Saving grand total, TOTAL SAVINGS, YOU SAVED, INSTANT SAVINGS, or member savings total in discountMinor. Those lines are retail/list-price savings, not tender discounts, and are often already reflected in item prices; keep them out of discountMinor unless the same line is clearly an actual coupon/off/discount that reduces the amount due. INSTANT SAVINGS specifically is the total of the per-line "X.XX-" instant savings you already counted from those individual minus lines; adding the summary too would double-count the discount.
    PROMOTION is a section label, not an item name. If a promotion header appears near coupon lines, use it only as context for discounts; keep the actual product line as the item name.
    Annotation lines such as "***BOB Count N***", "Bottom of Basket", member numbers, and store headers are not items; never assign an amount to them.
    F, T, or similar tax flag markers after item prices are tax flag text, not part of the item amount.
    A SUBTOTAL, SUB TOTAL, SUBTTL, or 小计 line is the pre-tax sum of the items and is only a checkpoint: never copy it into taxMinor, tipMinor, discountMinor, or totalMinor. taxMinor holds only a dedicated tax line (such as TAX, SALES TAX, GST, 税), which is far smaller than the subtotal; if no separate tax line is printed, set taxMinor to 0.
    Beverage container deposit lines such as CA REDEMP VA, CA CRV, CRV, REDEMP VAL, bottle deposit, container deposit, and recycling fee are mandatory fee-like charges that increase the amount due: sum every one of them into tipMinor. Count each deposit line separately, including repeated identical lines. They are not merchandise items, not discounts, and must never be dropped.
    An amount with a trailing minus sign, such as 8.00-, is negative. Such a line is a discount or instant savings, not a merchandise item: add its absolute value to discountMinor and do not create an item for it. Costco-style instant savings lines like "0000378935 / BEEF CHUCK 8.00-" only name the product they discount; the product already appears as its own printed line, so never create an extra item from the savings line.
    """

    private static let onlineOrderInstructions = """
    Online order screenshot rules:
    Order summary, Item(s) Subtotal, Total before tax, Estimated tax, Shipping & Handling, Free Shipping, and Grand Total are summary rows, not merchandise items.
    Treat Shipping & Handling, delivery fee, delivery charge, service fee, service charge, bag fee, handling fee, and similar positive fee lines as fee-like charges in tipMinor when they increase the amount due.
    If Shipping & Handling is exactly offset by Free Shipping, shipping discount, shipping promo, waived shipping, or a similar shipping waiver, net those shipping lines to zero. Do not treat Free Shipping as a merchandise coupon when it offsets Shipping & Handling.
    Treat Total before tax as a subtotal/checkpoint only; do not add it to items, taxMinor, tipMinor, discountMinor, totalMinor, or unassignedAmountLines.
    Use Grand Total as totalMinor when present.
    """

    private static func modeName(for inputKind: ReceiptInputKind) -> String {
        switch inputKind {
        case .onlineOrder:
            return "online order screenshot"
        case .physicalReceipt:
            return "physical store receipt"
        case .generic:
            return "generic receipt or order"
        }
    }
}
