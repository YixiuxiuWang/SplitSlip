import Foundation

public enum ReceiptVisionFallbackReason: String, Equatable, Sendable {
    case totalMismatch
    case suspectAmount
}

public struct ReceiptVisionFallbackDecision: Equatable, Sendable {
    public let reasons: Set<ReceiptVisionFallbackReason>
    public let suspectItemIndexes: [Int]

    public var shouldEscalate: Bool { !reasons.isEmpty }

    public init(reasons: Set<ReceiptVisionFallbackReason>, suspectItemIndexes: [Int]) {
        self.reasons = reasons
        self.suspectItemIndexes = suspectItemIndexes
    }
}

/// Decides when the paid/slow vision pass is worth using and whether its
/// answer is safer than the text-only draft. The existing validator and
/// SuspectAmountDetector remain the source of truth; this type only combines
/// their verdicts for the fallback path.
public enum ReceiptVisionFallbackPolicy {
    public static func decision(
        for receipt: ParsedReceipt,
        layout: OCRLayout
    ) -> ReceiptVisionFallbackDecision {
        let hasTotalMismatch = ParsedReceiptValidator.validate(receipt).contains {
            if case .totalMismatch = $0 { return true }
            return false
        }
        let droppedRows = SuspectAmountDetector.rowTextsWithDroppedAmountCharacters(in: layout)
        let suspectIndexes = receipt.items.indices.filter { index in
            !SuspectAmountDetector.reasons(
                for: receipt.items[index],
                // The review UI intentionally suppresses warnings once a receipt
                // balances. For escalation we need the detector's intrinsic
                // evidence too: the printed total can suffer the same OCR error.
                isReceiptReconciled: false,
                droppedCharacterRowTexts: droppedRows
            ).isEmpty
        }

        var reasons = Set<ReceiptVisionFallbackReason>()
        if hasTotalMismatch { reasons.insert(.totalMismatch) }
        if !suspectIndexes.isEmpty { reasons.insert(.suspectAmount) }
        return ReceiptVisionFallbackDecision(reasons: reasons, suspectItemIndexes: suspectIndexes)
    }

    /// A transport, timeout, or decode failure always returns the text result.
    /// A parseable vision result is also rejected when its validation/suspect
    /// score is not strictly better, avoiding a hallucinated "successful"
    /// response replacing a safer draft.
    public static func resolving(
        original: ParsedReceipt,
        layout: OCRLayout,
        correction: @Sendable () async throws -> ParsedReceipt
    ) async -> ParsedReceipt {
        do {
            let candidate = try await correction()
            return isStrictlyBetter(candidate, than: original, layout: layout) ? candidate : original
        } catch {
            return original
        }
    }

    private static func isStrictlyBetter(
        _ candidate: ParsedReceipt,
        than original: ParsedReceipt,
        layout: OCRLayout
    ) -> Bool {
        let candidateScore = qualityScore(candidate, layout: layout)
        let originalScore = qualityScore(original, layout: layout)
        if candidateScore.validationIssueCount != originalScore.validationIssueCount {
            return candidateScore.validationIssueCount < originalScore.validationIssueCount
        }
        if candidateScore.reconciliationGap != originalScore.reconciliationGap {
            return candidateScore.reconciliationGap < originalScore.reconciliationGap
        }
        return candidateScore.suspectItemCount < originalScore.suspectItemCount
    }

    private static func qualityScore(
        _ receipt: ParsedReceipt,
        layout: OCRLayout
    ) -> (validationIssueCount: Int, reconciliationGap: Int, suspectItemCount: Int) {
        let expected = receipt.itemTotalMinor + receipt.taxMinor + receipt.tipMinor - receipt.discountMinor
        return (
            ParsedReceiptValidator.validate(receipt).count,
            abs(expected - receipt.totalMinor),
            decision(for: receipt, layout: layout).suspectItemIndexes.count
        )
    }
}

/// Pure request-body builder shared by the app and `swift test`. Images are
/// inline JPEG data URLs using DeepSeek's documented OpenAI-compatible vision
/// message shape; image blocks live in a user message only.
public enum DeepSeekReceiptVisionRequestBuilder {
    public static let model = "deepseek-v4-flash-vision-exp"

    public static func bodyData(
        systemPrompt: String,
        ocrPrompt: String,
        previousJSON: String,
        correctionPrompt: String,
        jpegData: Data
    ) throws -> Data {
        let dataURL = "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
        let messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt],
            ["role": "user", "content": ocrPrompt],
            ["role": "assistant", "content": previousJSON],
            [
                "role": "user",
                "content": [
                    ["type": "text", "text": correctionPrompt],
                    [
                        "type": "image_url",
                        "image_url": ["url": dataURL, "detail": "original"]
                    ]
                ]
            ]
        ]
        let body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "max_tokens": 8192,
            "stream": true,
            "thinking": ["type": "disabled"],
            "response_format": ["type": "json_object"],
            "messages": messages
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }
}

/// Wire payload used by the vision correction pass. It is deliberately
/// lenient because a malformed optional field should become a validation
/// signal, not discard the already-usable text-only result.
public struct ReceiptVisionCorrectionPayload: Codable, Sendable {
    public let merchantName: String
    public let dateISO8601: String
    public let currency: Currency
    public let items: [Item]
    public let taxMinor: Int
    public let tipMinor: Int
    public let discountMinor: Int
    public let totalMinor: Int
    public let unassignedAmountLines: [String]?
    public let taxRateBasisPoints: Int?
    public let taxableBaseMinor: Int?

    public struct Item: Codable, Sendable {
        public let name: String
        public let quantity: Decimal
        public let amountMinor: Int
        public let line: Int?
        public let taxable: Bool?

        public init(name: String, quantity: Decimal, amountMinor: Int, line: Int?, taxable: Bool?) {
            self.name = name
            self.quantity = quantity
            self.amountMinor = amountMinor
            self.line = line
            self.taxable = taxable
        }

        private enum CodingKeys: String, CodingKey {
            case name, quantity, amountMinor, line, taxable
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? container.decode(String.self, forKey: .name)) ?? ""
            taxable = try? container.decode(Bool.self, forKey: .taxable)
            if let decimal = try? container.decode(Decimal.self, forKey: .quantity) {
                quantity = decimal
            } else if let text = try? container.decode(String.self, forKey: .quantity),
                      let decimal = Decimal(string: text) {
                quantity = decimal
            } else {
                quantity = 1
            }
            amountMinor = Self.lenientInt(container, .amountMinor)
            if let value = try? container.decode(Int.self, forKey: .line) {
                line = value
            } else if let text = try? container.decode(String.self, forKey: .line) {
                line = Int(text)
            } else {
                line = nil
            }
        }

        private static func lenientInt(
            _ container: KeyedDecodingContainer<CodingKeys>,
            _ key: CodingKeys
        ) -> Int {
            if let value = try? container.decode(Int.self, forKey: key) { return value }
            if let value = try? container.decode(Double.self, forKey: key) { return Int(value.rounded()) }
            if let text = try? container.decode(String.self, forKey: key), let value = Int(text) { return value }
            return 0
        }
    }

    private enum CodingKeys: String, CodingKey {
        case merchantName, dateISO8601, currency, items, taxMinor, tipMinor, discountMinor, totalMinor
        case unassignedAmountLines, taxRateBasisPoints, taxableBaseMinor
    }

    public init(receipt: ParsedReceipt, rows: [String]) {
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

    public init(from decoder: Decoder) throws {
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

    public func parsedReceipt(rows: [String], requestedCurrency: Currency) -> ParsedReceipt {
        ParsedReceipt(
            merchantName: merchantName,
            dateISO8601: dateISO8601,
            currency: requestedCurrency,
            items: items.map { item in
                let sourceLine = item.line.flatMap { line in
                    (1...rows.count).contains(line) ? rows[line - 1] : nil
                } ?? item.name
                return ParsedReceiptItem(
                    name: item.name,
                    quantity: item.quantity,
                    amountMinor: item.amountMinor,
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
            taxableBaseMinor: taxableBaseMinor,
            rawTextLines: rows
        )
    }

    private static func lenientInt(
        _ container: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys
    ) -> Int {
        if let value = try? container.decode(Int.self, forKey: key) { return value }
        if let value = try? container.decode(Double.self, forKey: key) { return Int(value.rounded()) }
        if let text = try? container.decode(String.self, forKey: key), let value = Int(text) { return value }
        return 0
    }
}
