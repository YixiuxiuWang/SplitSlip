import Foundation
import ReceiptSplitterCore

/// 让模型按商品名估出每 100g 营养，省掉手填。
///
/// **为什么敢让模型估**：营养值不是从小票上「读」出来的，而是常识——
/// 鸡胸肉每 100g 约 22g 蛋白，这是食物属性，跟哪张小票、哪家店都无关。
/// 模型答这类问题比 OCR 认淡墨数字靠谱得多。
///
/// **但必须防它瞎编**：`熟食卷五福` 这种店内自制品，模型根本不知道是什么，
/// 硬答就是编数。所以协议里要求它明确说「不认识」，而不是给个看着合理的数；
/// 估出来的档案也一律标成 `.estimated`，界面上跟手填的分开显示，
/// 而且**永远不覆盖用户手填的**。
final class NutritionEstimator: Sendable {
    private let apiKey: String
    private let transport: TrialPaidTransport
    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    /// 营养常识不需要长推理，用快模型；批量一次问完，省往返。
    private static let model = "deepseek-v4-flash"
    private static let idleTimeout: TimeInterval = 60
    /// 一次问多少个。太多会让单条回答变潦草，也顶到 max_tokens。
    static let batchSize = 20

    init(apiKey: String, session: URLSession? = nil) {
        self.apiKey = apiKey
        self.transport = TrialPaidTransport(session: session)
    }

    /// 待估的一个商品。原始英文行比翻译过的中文名可靠，两个都给模型。
    struct Request: Equatable, Sendable {
        let strictKey: String
        let looseKey: String
        let displayName: String
        let sourceLine: String?
        /// 票面已知的包装规格文本（如 "16 OZ"），帮模型判断单位重量。
        let packSizeText: String?
    }

    func estimate(_ requests: [Request]) async throws -> [PantryProfile] {
        guard !requests.isEmpty else { return [] }
        var results: [PantryProfile] = []
        for chunk in stride(from: 0, to: requests.count, by: Self.batchSize).map({
            Array(requests[$0..<min($0 + Self.batchSize, requests.count)])
        }) {
            results += try await estimateChunk(chunk)
        }
        return results
    }

    private func estimateChunk(_ requests: [Request]) async throws -> [PantryProfile] {
        let request = try makeRequest(for: requests)
        let content = try await streamedContent(for: request)
        let payload = try JSONDecoder().decode(EstimatePayload.self, from: Data(content.utf8))

        let byKey = Dictionary(requests.map { ($0.strictKey, $0) }, uniquingKeysWith: { first, _ in first })
        return payload.items.compactMap { entry -> PantryProfile? in
            // 模型说不认识就跳过——留空比留个编的数好。
            guard entry.known, let source = byKey[entry.key] else { return nil }
            guard let protein = entry.proteinPer100g, protein >= 0, protein <= 100 else { return nil }
            return PantryProfile(
                strictKey: source.strictKey,
                looseKey: source.looseKey,
                displayName: source.displayName,
                unitGrams: entry.unitGrams.flatMap { $0 > 0 ? Decimal($0) : nil },
                gramsPerMilliliter: entry.gramsPerMilliliter.flatMap { $0 > 0 ? Decimal($0) : nil },
                nutrition: PantryNutrition(
                    proteinGramsPer100g: Decimal(protein),
                    kcalPer100g: entry.kcalPer100g.flatMap { $0 > 0 ? Decimal($0) : nil }
                ),
                source: .estimated
            )
        }
    }

    // MARK: - 协议

    private struct EstimatePayload: Decodable {
        struct Entry: Decodable {
            let key: String
            let known: Bool
            let proteinPer100g: Double?
            let kcalPer100g: Double?
            let unitGrams: Double?
            let gramsPerMilliliter: Double?
        }
        let items: [Entry]
    }

    static let systemPrompt = """
    You estimate nutrition facts for grocery items from a receipt.

    Return exactly one JSON object: {"items": [{"key": String, "known": Bool, \
    "proteinPer100g": Number|null, "kcalPer100g": Number|null, \
    "unitGrams": Number|null, "gramsPerMilliliter": Number|null}]}

    Echo back the exact "key" you were given for every input item, in the same order.

    known=true ONLY when you can identify the actual food from the name. \
    Set known=false for store-prepared or ambiguous items you cannot identify \
    (deli combos, unlabeled house items, unreadable OCR fragments), for non-food \
    items (paper towels, detergent), and whenever you would be guessing. \
    A missing value is useful; an invented one is worse than useless because the \
    user will trust it. Never guess to fill the field.

    proteinPer100g and kcalPer100g describe the food as sold (raw weight for raw \
    meat, dry weight for dry goods), per 100 grams.

    unitGrams is the typical net weight of ONE package, in grams. Give it only for \
    items sold in standard packages where you are confident of the size. Leave it \
    null for anything sold by weight (fresh meat, produce sold per pound) — those \
    vary per purchase and a fixed number would be wrong.

    gramsPerMilliliter is density; give it only for liquids (milk ~1.03, oil ~0.92, \
    soy sauce ~1.2). Leave null otherwise.

    Item names may be Chinese translations of the original English receipt line; \
    the English line is more reliable when the two disagree. OCR noise is common.
    """

    private func makeRequest(for requests: [Request]) throws -> URLRequest {
        let lines = requests.map { request -> String in
            var parts = ["key: \(request.strictKey)", "name: \(request.displayName)"]
            if let sourceLine = request.sourceLine, !sourceLine.isEmpty {
                parts.append("receipt line: \(sourceLine)")
            }
            if let packSize = request.packSizeText {
                parts.append("printed size: \(packSize)")
            }
            return "- " + parts.joined(separator: " | ")
        }
        let userPrompt = "Estimate nutrition for these \(requests.count) items:\n" + lines.joined(separator: "\n")

        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = Self.idleTimeout
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // 同 DeepSeekReceiptParser：v4 默认开思考模式，会把 max_tokens 吃光导致正文为空。
        let body: [String: Any] = [
            "model": Self.model,
            "temperature": 0,
            "max_tokens": 4096,
            "stream": true,
            "thinking": ["type": "disabled"],
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        return urlRequest
    }

    private func streamedContent(for request: URLRequest) async throws -> String {
        let (bytes, response) = try await transport.bytes(for: request)
        if let httpResponse = response as? HTTPURLResponse, !(200..<300).contains(httpResponse.statusCode) {
            throw NutritionEstimatorError.invalidStatusCode(httpResponse.statusCode)
        }
        var content = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data: ") else { continue }
            let payload = String(line.dropFirst("data: ".count))
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let piece = delta["content"] as? String else { continue }
            content += piece
        }
        guard !content.isEmpty else { throw NutritionEstimatorError.emptyResponse }
        return content
    }
}

enum NutritionEstimatorError: LocalizedError {
    case invalidStatusCode(Int)
    case emptyResponse
    case missingAPIKey

    var errorDescription: String? {
        switch self {
        case .invalidStatusCode(let code): "营养估算请求失败（HTTP \(code)）"
        case .emptyResponse: "营养估算返回了空结果"
        case .missingAPIKey: "当前版本不提供自动估算"
        }
    }
}
