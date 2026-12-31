import Foundation
import ReceiptSplitterCore

/// 记住"这家店属于哪一类"。同一家店的分类几乎永远不变，所以问过一次模型之后
/// 就不该再问第二次；用户亲手改过的更要记住，免得反复纠正同一家店。
protocol MerchantCategoryMemorizing: Sendable {
    func category(forMerchantKey key: String) -> (category: ReceiptCategory, source: ReceiptCategorySource)?
    func remember(_ category: ReceiptCategory, forMerchantKey key: String, source: ReceiptCategorySource)
    /// 忘掉这家店。用户把分类改回"其他"就是在说"别再替我猜这家店了"。
    func forget(merchantKey key: String)
}

final class UserDefaultsMerchantCategoryMemory: MerchantCategoryMemorizing, @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey = "merchantCategoryMemory.v1"
    /// 超过这个条数就丢最旧的。一个人一辈子也去不了几百家店，这只是防脏数据无限涨。
    private let capacity = 300

    init(defaults: UserDefaults = .standard) {
        #if DEBUG && targetEnvironment(simulator)
        let defaults = FishUIFixture.current == nil ? defaults : FishUIFixture.defaults
        #endif
        self.defaults = defaults
    }

    func category(forMerchantKey key: String) -> (category: ReceiptCategory, source: ReceiptCategorySource)? {
        guard !key.isEmpty, let entry = loadEntries()[key],
              let rawCategory = entry["category"],
              let category = ReceiptCategory(rawValue: rawCategory) else { return nil }
        let source = entry["source"].flatMap(ReceiptCategorySource.init(rawValue:)) ?? .model
        return (category, source)
    }

    func remember(_ category: ReceiptCategory, forMerchantKey key: String, source: ReceiptCategorySource) {
        guard !key.isEmpty else { return }
        var entries = loadEntries()
        // 用户的选择是事实，模型的答案只是猜测——猜测不许覆盖事实。
        if let existing = entries[key], existing["source"] == ReceiptCategorySource.user.rawValue, source != .user {
            return
        }
        entries[key] = [
            "category": category.rawValue,
            "source": source.rawValue,
            // 只用来排淘汰顺序，秒级时间戳字符串排序即可，没必要拖个 DateFormatter。
            "updatedAt": String(format: "%013.0f", Date().timeIntervalSince1970)
        ]
        if entries.count > capacity {
            let excess = entries.count - capacity
            // 先淘汰模型缓存再淘汰用户事实：模型的答案丢了大不了重问一次，
            // 用户亲手改过的分类丢了就是让他再改一遍。
            let evictable = entries.sorted { lhs, rhs in
                let lhsIsUser = lhs.value["source"] == ReceiptCategorySource.user.rawValue
                let rhsIsUser = rhs.value["source"] == ReceiptCategorySource.user.rawValue
                if lhsIsUser != rhsIsUser { return !lhsIsUser }
                return (lhs.value["updatedAt"] ?? "") < (rhs.value["updatedAt"] ?? "")
            }
            for key in evictable.prefix(excess).map(\.key) {
                entries.removeValue(forKey: key)
            }
        }
        defaults.set(entries, forKey: storageKey)
    }

    func forget(merchantKey key: String) {
        guard !key.isEmpty else { return }
        var entries = loadEntries()
        guard entries.removeValue(forKey: key) != nil else { return }
        defaults.set(entries, forKey: storageKey)
    }

    private func loadEntries() -> [String: [String: String]] {
        defaults.dictionary(forKey: storageKey) as? [String: [String: String]] ?? [:]
    }
}

/// 模型给出的分类判断。`evidence` 是模型自己标的决定性依据，用来判断这条结论
/// 是"绑在商家上的"（可以缓存）还是"绑在这一篮子商品上的"（不能缓存——同一个
/// Costco 这次买菜下次买轮胎）。
struct ReceiptCategoryVerdict: Equatable, Sendable {
    let category: ReceiptCategory
    let confidence: Double
    let evidence: String?
}

protocol ReceiptCategoryClassifying: Sendable {
    func classify(receipt: ParsedReceipt) async throws -> ReceiptCategoryVerdict?
}

final class DeepSeekReceiptCategoryClassifier: ReceiptCategoryClassifying, @unchecked Sendable {
    private let apiKey: String
    private let transport: TrialPaidTransport
    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    /// 输出恒定三个字段，几十个 token。给 5 秒足够了——超过就说明链路有问题，
    /// 答案已经没有价值。绝不能沿用解析器那个 60 秒（那是为流式长生成设的）。
    private static let requestTimeout: TimeInterval = 5
    /// 单张票最多喂 40 行商品，剩下的折成一行合计，保证占比的分母不失真。
    private static let maxItemLines = 40

    private static let systemPrompt = """
    你是小票分类器。根据商家名和商品列表，判定整张小票属于哪一个消费类别。只输出 JSON，不解释、不输出 markdown。

    【可选类别】只能用下面 7 个小写英文值，禁止新造、禁止大写、禁止中文：
    - dining 餐饮：餐厅、快餐、咖啡店、奶茶店、酒吧、食堂、外卖平台（DoorDash / Uber Eats / Grubhub / 饿了么），以及商场超市里独立结账的现制餐饮档口。
    - groceries 生鲜日用：超市、菜市、便利店买回家的生鲜、包装食品、酒水饮料，以及消耗型日用品（纸巾、洗衣液、洗发水、牙膏、垃圾袋、尿布、清洁剂、电池、保鲜膜）。
    - transport 交通：燃油、电车充电、停车费、过路费、洗车、修车保养、轮胎、机油、网约车、出租、公交地铁、机票火车票。
    - entertainment 娱乐：电影、演出、展览、景点门票、游戏、桌游、书籍玩具、健身房、KTV、娱乐订阅。
    - home 居家：耐用家居——家具、床品、厨具餐具、灯具、收纳、装修建材、五金工具、油漆、园艺、家用电器。
    - health 医疗：处方药、OTC 药品、维生素保健品、蛋白粉、医疗器械与耗材、诊所/牙科/验光/理疗账单。
    - other 其他：以上都不是。服装鞋帽、美妆护肤、电子数码、宠物食品与用品、礼品卡、理发美甲干洗、办公文具、捐款、罚款一律 other——不许硬塞进 home 或 entertainment。

    【判定步骤】严格按顺序执行，命中即停：
    1. 商家硬绑定：餐馆/咖啡奶茶/酒吧/外卖平台 → dining；影院/剧场/景点/游戏厅/健身房 → entertainment；网约车/停车场/收费站/修车行/轮胎店/加油站品牌 → transport；诊所/牙科/医院/眼镜店 → health；家居建材店（Home Depot、Lowe's、IKEA、Bed Bath）→ home。
    2. 燃油覆盖：商品里出现燃油或车辆服务（UNLEADED / DIESEL / GAL / PUMP / 汽油 / CAR WASH / 洗车 / 充电）→ transport，无视同票的零食饮料。
    3. 金额占比：每个商品单独定类，按金额求和，占比最高且 ≥50% 的类别胜出；商品都没有金额时才按件数。
    4. 没有任何类别 ≥50% → 用商家默认类：超市/大卖场/便利店/药妆店 → groceries；百货、网店、说不清的商家 → other。
    5. 商品为空或全是看不懂的缩写 → 只按商家判；商家也判不出 → other。

    【固定裁决】优先于第 3 步的直觉：
    - 判 dining 的唯一依据是"商家是餐饮场所"，不是"商品是食物"。超市里的熟食、烧腊、烤鸡、寿司、沙拉吧、面包、咖啡豆、速冻半成品一律 groceries。
    - 超市内独立结账的美食广场小票（只有热狗、披萨、汽水这类现制餐食）算 dining。
    - 超市买的酒算 groceries；酒吧餐厅喝的酒算 dining。永远不判 entertainment。
    - 消耗型日用品算 groceries，耐用家居算 home；同票时按金额占比裁决。
    - 药妆店（CVS、Walgreens、Rite Aid）：药品与医疗用品金额占比 ≥50% 才判 health，否则 groceries。
    - 维生素、保健品、蛋白粉算 health；运动饮料、代餐棒、婴儿奶粉算 groceries。
    - 单杯饮品、单份餐食这类小额票，只看商家是不是餐饮场所，不要因为金额小就判 other。
    - 商品名可能是英文原文，也可能已被翻译成中文，两种都要能认。

    【置信度】confidence 取两位小数：第 1、2 步命中 → 0.90～0.98；第 3 步 → 等于胜出类别的金额占比，封顶 0.95；第 4 步 → 0.35～0.50；第 5 步 → ≤0.30。

    【输出】只返回这一个 JSON 对象：
    {"category":"<7 选 1>","confidence":<0-1>,"evidence":"<输入里原样出现的商家名或决定性商品名，≤24 字符>"}
    """

    init(apiKey: String, session: URLSession? = nil) {
        self.apiKey = apiKey
        self.transport = TrialPaidTransport(session: session)
    }

    func makeRequest(receipt: ParsedReceipt) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": "deepseek-v4-flash",
            "temperature": 0,
            // 输出就三个字段，200 足够；同时天然封住跑飞的生成。
            "max_tokens": 200,
            // v4 默认开思考模式，不显式关掉推理 token 会吃光 max_tokens 导致正文为空。
            "thinking": ["type": "disabled"],
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": Self.userPrompt(for: receipt)]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// 商品按金额降序——占比法只关心大头，截断才是安全的。
    static func userPrompt(for receipt: ParsedReceipt) -> String {
        let merchant = receipt.merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = receipt.items.sorted { $0.amountMinor > $1.amountMinor }
        let head = sorted.prefix(maxItemLines)
        var lines = head.map { "\($0.name) | \(Self.amountText($0.amountMinor))" }
        let tail = sorted.dropFirst(maxItemLines)
        if !tail.isEmpty {
            let tailAmount = tail.reduce(0) { $0 + $1.amountMinor }
            lines.append("其他商品(共 \(tail.count) 件) | \(Self.amountText(tailAmount))")
        }
        let itemBlock = lines.isEmpty ? "（无商品行）" : lines.joined(separator: "\n")
        return """
        商家：\(merchant.isEmpty ? "未知" : merchant)
        合计：\(receipt.currency.rawValue) \(Self.amountText(receipt.totalMinor))
        商品（名称 | 金额，已按金额降序）：
        \(itemBlock)
        """
    }

    private static func amountText(_ minorUnits: Int) -> String {
        let absolute = abs(minorUnits)
        let minor = absolute % 100
        return "\(minorUnits < 0 ? "-" : "")\(absolute / 100).\(minor < 10 ? "0\(minor)" : "\(minor)")"
    }

    func classify(receipt: ParsedReceipt) async throws -> ReceiptCategoryVerdict? {
        let request = try makeRequest(receipt: receipt)
        let (data, response) = try await transport.data(for: request)
        if let httpResponse = response as? HTTPURLResponse, !(200..<300).contains(httpResponse.statusCode) {
            throw DeepSeekReceiptParserError.invalidStatusCode(httpResponse.statusCode)
        }
        let completion = try JSONDecoder().decode(CategoryChatCompletionResponse.self, from: data)
        guard let content = completion.choices.first?.message.content else {
            throw DeepSeekReceiptParserError.missingContent
        }
        let payload = try JSONDecoder().decode(CategoryPayload.self, from: Data(content.utf8))
        return payload.verdict
    }
}

/// 分类的四级解析：用户记忆 → 本地词表 → 模型缓存 → 真的去问模型。
/// 前三级零网络，所以常去的店永远不会产生请求。
struct ReceiptCategoryResolver: Sendable {
    let classifier: ReceiptCategoryClassifying
    let memory: MerchantCategoryMemorizing
    /// 低于这个置信度的答案直接丢掉：nil 和 .other 在统计里等价，与其塞进一个
    /// 可能错的桶，不如留空让用户自己选。
    var minimumConfidence: Double = 0.55
    /// 只有"绑在商家上"且笃定的答案才值得缓存——同一个 Costco 这次买菜、下次买轮胎，
    /// 按篮子得出的结论缓存下来就是错的。
    var cacheableConfidence: Double = 0.90

    /// 前三级，同步、免费、可离线。命中就不必再起任何异步任务。
    func localCategory(for receipt: ParsedReceipt, ocrTextLines: [String] = []) -> ReceiptCategoryGuess? {
        let key = ReceiptCategoryRules.merchantKey(receipt.merchantName)
        let remembered = memory.category(forMerchantKey: key)
        if let remembered, remembered.source == .user {
            return ReceiptCategoryGuess(category: remembered.category, source: .user)
        }

        let guess = ReceiptCategoryRules.localGuess(for: receipt, ocrTextLines: ocrTextLines)
        // 商品名蒙出来的（itemVote）不如问过一次的模型答案可信，也不该盖住它——
        // 否则这家店的缓存永远查不到，每张票都要重新问一次模型。
        if let guess, guess.source != .itemVote {
            return guess
        }
        if let remembered {
            return ReceiptCategoryGuess(category: remembered.category, source: remembered.source)
        }
        return guess
    }

    /// 第四级。永不抛错：分类失败只是少填一个下拉框，比翻译失败还轻。
    func remoteCategory(for receipt: ParsedReceipt) async -> ReceiptCategory? {
        guard let verdict = await verdictBeforeDeadline(for: receipt) else { return nil }
        guard verdict.confidence >= minimumConfidence else { return nil }
        // 模型拿不准时最爱吐 other。把它当"没有意见"而不是一个答案——否则它会把
        // 本地词表已经判对的结果擦掉。策略放在这一层，换任何 classifier 实现都成立。
        guard verdict.category != .other else { return nil }

        let merchant = receipt.merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
        let evidence = verdict.evidence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isMerchantBound = !merchant.isEmpty && !evidence.isEmpty
            && (merchant.localizedCaseInsensitiveContains(evidence) || evidence.localizedCaseInsensitiveContains(merchant))
        if verdict.confidence >= cacheableConfidence && isMerchantBound {
            memory.remember(verdict.category, forMerchantKey: ReceiptCategoryRules.merchantKey(merchant), source: .model)
        }
        return verdict.category
    }

    /// 和一个死线赛跑。光靠 `URLRequest.timeoutInterval` 不够——它只管"多久没收到
    /// 新数据"，卡在 DNS/TLS 握手时照样能拖住校对页。这是今天不存在的一种卡死，
    /// 不能因为加了个下拉框就引进来。
    private func verdictBeforeDeadline(for receipt: ParsedReceipt) async -> ReceiptCategoryVerdict? {
        await withTaskGroup(of: ReceiptCategoryVerdict?.self) { group in
            let classifier = classifier
            group.addTask { (try? await classifier.classify(receipt: receipt)) ?? nil }
            // 3 秒。这是一个几十 token 的生成，超过 3 秒就说明链路有问题；而这段
            // 等待是**挡在校对页前面**的（中文小票的翻译会短路成 0 耗时，分类就是
            // 唯一还在跑的那一个），宁可不填分类也不让用户干等。
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// 用户在校对页真的动了分类下拉框时调这个，把它记成这家店的事实。
    ///
    /// 只在"用户亲手选择"这一刻记，不在存盘时回头猜。之前那版是存盘时重算一遍建议、
    /// 和最终分类比对，不一样就当用户改过——但重算时 OCR 行已经拿不到、商品名又
    /// 已经被翻译成中文，重算出来的建议和当初根本不同源，于是把模型的猜测写成了
    /// 不可覆盖的 `.user` 记录。宁可少学一次，也不能凭空造一条用户事实。
    ///
    /// 选"其他"＝"别再替我猜这家店"：不是记一条 `.other`（各层都把它当"没意见"，
    /// 记下来等于永久冻结），而是把这家店已有的记忆删掉。否则用户对着一家被规则或
    /// 模型判错的店改成"其他"就是彻底的空操作，错的分类每次都回来。
    func rememberUserChoice(_ category: ReceiptCategory, merchantName: String) {
        let trimmed = merchantName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let key = ReceiptCategoryRules.merchantKey(trimmed)
        guard category != .other else {
            memory.forget(merchantKey: key)
            return
        }
        memory.remember(category, forMerchantKey: key, source: .user)
    }
}

private struct CategoryPayload: Decodable {
    let category: String?
    let confidence: Double?
    let evidence: String?

    /// 宽容解析：模型吐了枚举外的字符串、少了字段、置信度不是数字——一律当"没答"，
    /// 而不是让整条链路报错。
    var verdict: ReceiptCategoryVerdict? {
        guard let raw = category?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let parsed = ReceiptCategory(rawValue: raw) ?? Self.aliases[raw] else { return nil }
        return ReceiptCategoryVerdict(category: parsed, confidence: confidence ?? 0, evidence: evidence)
    }

    private static let aliases: [String: ReceiptCategory] = [
        "food": .dining, "restaurant": .dining, "dining out": .dining, "餐饮": .dining,
        "grocery": .groceries, "supermarket": .groceries, "生鲜": .groceries, "日用": .groceries,
        "gas": .transport, "fuel": .transport, "transportation": .transport, "交通": .transport,
        "pharmacy": .health, "medical": .health, "医疗": .health, "药店": .health,
        "household": .home, "furniture": .home, "居家": .home, "家居": .home,
        "movie": .entertainment, "fun": .entertainment, "娱乐": .entertainment
    ]
}

private struct CategoryChatCompletionResponse: Decodable {
    let choices: [Choice]

    struct Choice: Decodable {
        let message: Message
    }

    struct Message: Decodable {
        let content: String?
    }
}
