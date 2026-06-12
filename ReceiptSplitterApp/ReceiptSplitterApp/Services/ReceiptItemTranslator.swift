import Foundation
import ReceiptSplitterCore

struct TranslatedReceiptItem: Equatable, Sendable {
    let name: String
    let icon: String?
}

protocol ReceiptItemTranslationCaching {
    func translation(forNormalizedName name: String) -> TranslatedReceiptItem?
    func store(_ translations: [String: TranslatedReceiptItem])
}

final class UserDefaultsReceiptItemTranslationCache: ReceiptItemTranslationCaching {
    // v2：值从纯中文名升级为 {name, icon}；旧 v1 缓存直接弃用（会自动重建）
    private static let storageKey = "receiptItemTranslationCache.v2"
    private static let maxEntries = 1000
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func translation(forNormalizedName name: String) -> TranslatedReceiptItem? {
        guard let entry = loadEntries()[name], let translatedName = entry["name"] else { return nil }
        return TranslatedReceiptItem(name: translatedName, icon: entry["icon"])
    }

    func store(_ translations: [String: TranslatedReceiptItem]) {
        guard !translations.isEmpty else { return }
        var entries = loadEntries()
        for (key, value) in translations {
            var entry = ["name": value.name]
            if let icon = value.icon, !icon.isEmpty {
                entry["icon"] = icon
            }
            entries[key] = entry
        }
        if entries.count > Self.maxEntries {
            entries = entries.filter { translations[$0.key] != nil }
        }
        defaults.set(entries, forKey: Self.storageKey)
    }

    private func loadEntries() -> [String: [String: String]] {
        defaults.dictionary(forKey: Self.storageKey) as? [String: [String: String]] ?? [:]
    }
}

final class DeepSeekReceiptItemTranslator {
    private let apiKey: String
    private let session: URLSession
    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    private static let requestTimeout: TimeInterval = 60

    private static let systemPrompt = """
    你把小票上的外文商品名翻译成简洁的简体中文商品名，并为每个商品选一个最贴切的单个 emoji 图标。
    品牌使用常见中文译名；保留口味、规格等关键信息；缩写或无法确定含义的商品名保留原文。
    只返回一个 JSON 对象：{"translations": {"<原文>": {"name": "<中文名>", "icon": "<单个emoji>"}}}。
    translations 的 key 必须与输入的商品名逐字一致，不要增删 key；选不出合适 emoji 时 icon 用 "🛒"。
    """

    init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    func makeRequest(itemNames: [String], merchantName: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let userPrompt = """
        商家：\(merchantName)
        商品名：
        \(itemNames.joined(separator: "\n"))
        """
        let body: [String: Any] = [
            "model": "deepseek-v4-flash",
            "temperature": 0,
            "max_tokens": 4096,
            "thinking": ["type": "disabled"],
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    func translate(itemNames: [String], merchantName: String) async throws -> [String: TranslatedReceiptItem] {
        let request = try makeRequest(itemNames: itemNames, merchantName: merchantName)
        let (data, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse, !(200..<300).contains(httpResponse.statusCode) {
            throw DeepSeekReceiptParserError.invalidStatusCode(httpResponse.statusCode)
        }

        let completion = try JSONDecoder().decode(TranslationChatCompletionResponse.self, from: data)
        guard let content = completion.choices.first?.message.content else {
            throw DeepSeekReceiptParserError.missingContent
        }
        let payload = try JSONDecoder().decode(TranslationPayload.self, from: Data(content.utf8))
        return payload.translations.compactMapValues { entry in
            guard let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                return nil
            }
            return TranslatedReceiptItem(name: name, icon: entry.icon?.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

struct ReceiptItemTranslationService {
    let translator: DeepSeekReceiptItemTranslator
    let cache: ReceiptItemTranslationCaching

    /// Replaces non-Chinese item names with cached or freshly fetched Chinese
    /// names. Never throws: anything that cannot be translated keeps its
    /// original name, so a translation outage only degrades readability.
    func translatingItemNames(in receipt: ParsedReceipt) async -> ParsedReceipt {
        var resolved: [String: TranslatedReceiptItem] = [:]
        var pendingOriginals: [String] = []
        for item in receipt.items {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.needsTranslation(name) else { continue }
            let key = Self.normalizedKey(name)
            guard resolved[key] == nil else { continue }
            if let cached = cache.translation(forNormalizedName: key) {
                resolved[key] = cached
            } else if !pendingOriginals.contains(where: { Self.normalizedKey($0) == key }) {
                pendingOriginals.append(name)
            }
        }

        if !pendingOriginals.isEmpty,
           let fetched = try? await translator.translate(itemNames: pendingOriginals, merchantName: receipt.merchantName) {
            var newEntries: [String: TranslatedReceiptItem] = [:]
            for original in pendingOriginals {
                guard let translated = fetched[original] else { continue }
                let key = Self.normalizedKey(original)
                resolved[key] = translated
                newEntries[key] = translated
                // 同时按译名建索引，展示层按中文名查 emoji 时能命中
                newEntries[Self.normalizedKey(translated.name)] = translated
            }
            cache.store(newEntries)
        }

        guard !resolved.isEmpty else { return receipt }
        var translatedReceipt = receipt
        for index in translatedReceipt.items.indices {
            let name = translatedReceipt.items[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.needsTranslation(name),
                  let translated = resolved[Self.normalizedKey(name)] else { continue }
            translatedReceipt.items[index].name = translated.name
        }
        return translatedReceipt
    }

    static func needsTranslation(_ name: String) -> Bool {
        !name.isEmpty && name.range(of: #"\p{Han}"#, options: .regularExpression) == nil
    }

    static func normalizedKey(_ name: String) -> String {
        name.lowercased()
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }
}

private struct TranslationPayload: Decodable {
    let translations: [String: Entry]

    /// 宽容解码：值既可以是新版 {name, icon} 对象，也兼容旧版纯字符串。
    struct Entry: Decodable {
        let name: String?
        let icon: String?

        enum CodingKeys: String, CodingKey {
            case name, icon
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
                name = text
                icon = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try? container.decode(String.self, forKey: .name)
            icon = try? container.decode(String.self, forKey: .icon)
        }
    }
}

private struct TranslationChatCompletionResponse: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String
    }
}
