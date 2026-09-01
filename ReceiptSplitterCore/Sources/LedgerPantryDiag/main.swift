import Foundation
import ReceiptSplitterCore

// Dev-only：读一份账本备份 JSON（App 里「导出备份」产出的 记账备份-*.json），
// 报口粮/营养构想的几个关键指标：
//
// - **跨票身份**（gate）：同一个商品在不同小票上认不认得出是同一个。
//   认得出，商品档案表才查得到、库存才认得出「这袋牛肉就是上周那袋」。
// - **重量覆盖率**：没有克数就没有蛋白质，这是整套估算的命脉。
// - **采购速率 / 复购周期**：稳态假设下就是消耗速率。
//
// 分组和速率都走 Core 里的 `PantryPurchaseHistory`，跟 App 用的是同一套口径
// （也就有同一套测试兜底），这里只负责把数字排版打出来。不进 App。

// MARK: - 输入

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    let tool = (arguments.first as NSString?)?.lastPathComponent ?? "LedgerPantryDiag"
    FileHandle.standardError.write(Data("""
    用法: \(tool) <记账备份-YYYYMMDD-HHmm.json>

    备份从 App 的设置页导出。没有备份就没有语料，这个工具跑不出任何结论。

    """.utf8))
    exit(2)
}

/// 备份信封的最小解码形状。快照里其余的键（人、结算、分摊）用不上，忽略即可；
/// 小票和商品行直接解成 Core 的正式类型，省得口径漂移。
struct BackupEnvelope: Decodable {
    struct Snapshot: Decodable {
        let receipts: [Receipt]
        let receiptItems: [ReceiptItem]
    }
    let snapshot: Snapshot
}

let path = arguments[1]
guard let raw = FileManager.default.contents(atPath: path) else {
    FileHandle.standardError.write(Data("读不到文件: \(path)\n".utf8))
    exit(1)
}

let envelope: BackupEnvelope
do {
    envelope = try JSONDecoder().decode(BackupEnvelope.self, from: raw)
} catch {
    FileHandle.standardError.write(Data("解不开这个备份: \(error)\n".utf8))
    exit(1)
}

let receipts = envelope.snapshot.receipts
let items = envelope.snapshot.receiptItems
let receiptsById = Dictionary(receipts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

guard !items.isEmpty else {
    print("备份里没有商品行，没什么可分析的。")
    exit(0)
}

// MARK: - 排版小工具

func money(_ minor: Int) -> String { String(format: "%.2f", Double(minor) / 100) }
func money(_ minor: Double) -> String { String(format: "%.2f", minor / 100) }
func percent(_ part: Int, _ whole: Int) -> String {
    guard whole > 0 else { return "0.0%" }
    return String(format: "%.1f%%", Double(part) / Double(whole) * 100)
}
/// 中日韩字符在等宽终端里占两格，按字符数补空格会错位。
func displayWidth(_ text: String) -> Int {
    text.unicodeScalars.reduce(0) { width, scalar in
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3,
             0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6:
            width + 2
        default:
            width + 1
        }
    }
}
func pad(_ text: String, to width: Int) -> String {
    text + String(repeating: " ", count: max(0, width - displayWidth(text)))
}

// MARK: - 概况

let totalAmount = items.reduce(0) { $0 + $1.amountMinor }
let withSourceLine = items.filter {
    ($0.sourceLineReference?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
}.count
let withRawText = receipts.filter { !($0.rawTextLines ?? []).isEmpty }.count

let dates = receipts.map(\.date).sorted()
let formatter = DateFormatter()
formatter.dateFormat = "yyyy-MM-dd"
let spanDays = dates.count >= 2
    ? Calendar.current.dateComponents([.day], from: dates.first!, to: dates.last!).day ?? 0
    : 0

print("=== 账本口粮分析 ===\n")
print("小票      : \(receipts.count) 张")
if let first = dates.first, let last = dates.last {
    print("日期跨度  : \(formatter.string(from: first)) ~ \(formatter.string(from: last))"
          + "  (\(spanDays) 天 ≈ \(String(format: "%.1f", Double(spanDays) / 7)) 周)")
}
print("商品行    : \(items.count) 条，合计 $\(money(totalAmount))")
print("带原始行  : \(withSourceLine) 条 (\(percent(withSourceLine, items.count)))"
      + "  ← 没有原始行的只能拿翻译过的中文名当键，规格也没了")
print("存了原文  : \(withRawText) 张 (\(percent(withRawText, receipts.count)))"
      + "  ← rawTextLines，认出新副行版式时能回头补的那份后路")
print("")

// MARK: - Gate：跨票身份

/// 一个键在**几张不同小票**上出现过。同一张票上买两条一样的牛腱不算跨票复购。
func report(label: String, keyPath: (PantryItemKey) -> String) {
    var receiptsPerKey: [String: Set<UUID>] = [:]
    var linesPerKey: [String: Int] = [:]
    var amountPerKey: [String: Int] = [:]
    for item in items {
        let key = keyPath(PantryItemKeyBuilder.make(sourceLine: item.sourceLineReference, fallbackName: item.name))
        receiptsPerKey[key, default: []].insert(item.receiptId)
        linesPerKey[key, default: 0] += 1
        amountPerKey[key, default: 0] += item.amountMinor
    }

    let repeated = receiptsPerKey.filter { $0.value.count >= 2 }
    let repeatedLines = repeated.keys.reduce(0) { $0 + (linesPerKey[$1] ?? 0) }
    let repeatedAmount = repeated.keys.reduce(0) { $0 + (amountPerKey[$1] ?? 0) }

    print("--- \(label) ---")
    print("去重后键数        : \(receiptsPerKey.count)")
    print("跨 ≥2 张票的键    : \(repeated.count)")
    print("  覆盖商品行      : \(repeatedLines) / \(items.count)  (\(percent(repeatedLines, items.count)))")
    print("  覆盖金额        : $\(money(repeatedAmount)) / $\(money(totalAmount))"
          + "  (\(percent(repeatedAmount, totalAmount)))")
    print("")
}

print("### Gate：同一商品跨票认不认得出 ###\n")
report(label: "严格键（保留 ORGANIC/品牌，≈ SKU 级）") { $0.strict }
report(label: "宽松键（去品牌限定词，≈ 食物级）") { $0.loose }

// MARK: - 重量覆盖率
//
// 没有克数就没有蛋白质。称重商品的重量来自票面副行（`WeightSubLineAttacher`），
// 包装商品的来自商品名里的规格。两条路都拿不到的，只能靠商品档案表手填或扫标签。

let weighed = items.filter { $0.weight != nil }
let weighedGrams = weighed.compactMap { $0.weight?.grams }.reduce(Decimal(0), +)
let sizedOnly = items.filter { item in
    item.weight == nil
        && PantryItemKeyBuilder.make(sourceLine: item.sourceLineReference, fallbackName: item.name).packSize != nil
}
let noGrams = items.count - weighed.count - sizedOnly.count

print("### 重量覆盖率 ###\n")
print("按磅副行拿到重量  : \(weighed.count) / \(items.count)  (\(percent(weighed.count, items.count)))"
      + "  合计 \(NSDecimalNumber(decimal: weighedGrams).doubleValue.rounded()) g")
print("只有包装规格      : \(sizedOnly.count)  (\(percent(sizedOnly.count, items.count)))")
print("两者都没有        : \(noGrams)  (\(percent(noGrams, items.count)))  ← 这批只能手填/扫标签")
print("")

// MARK: - 采购速率 / 复购周期

let products = PantryPurchaseHistory.products(receipts: receipts, items: items)
let rated = products.filter { $0.confidence != .insufficient }

print("### 采购速率 / 复购周期 ###\n")
print("归并出的商品      : \(products.count) 个")
print("买过 ≥2 次        : \(rated.count) 个"
      + "  (可用 \(products.filter { $0.confidence == .usable }.count)"
      + " / 粗略 \(products.filter { $0.confidence == .rough }.count))")
print("")

if rated.isEmpty {
    print("没有任何商品在两个不同日期买过——要么语料太少，要么名字对不齐。")
    print("两种情况都说明现在还回答不了 gate。")
} else {
    print(pad("商品", to: 30) + pad("次数", to: 6) + pad("复购间隔", to: 11)
          + pad("周均花费", to: 11) + pad("周均重量", to: 12) + "可信度")
    for product in rated.sorted(by: { ($0.weeklySpendMinor ?? 0) > ($1.weeklySpendMinor ?? 0) }).prefix(20) {
        let name = displayWidth(product.key) > 28 ? String(product.key.prefix(26)) + "…" : product.key
        let interval = product.averageIntervalDays.map { String(format: "%.1f 天", $0) } ?? "—"
        let spend = product.weeklySpendMinor.map { "$" + money($0) } ?? "—"
        let grams = product.weeklyGrams.map { String(format: "%.0f g", $0) } ?? "—"
        print(pad(name, to: 30) + pad("\(product.purchaseCount)", to: 6) + pad(interval, to: 11)
              + pad(spend, to: 11) + pad(grams, to: 12) + product.confidence.rawValue)
    }

    let stale = rated.filter { ($0.daysSinceLastPurchase ?? 0) > ($0.averageIntervalDays.map { Int($0 * 2) } ?? .max) }
    if !stale.isEmpty {
        print("\n超过两个周期没再买的（存货吃完了？还是不吃了？）：")
        for product in stale.prefix(10) {
            print("  \(product.key) —— 已 \(product.daysSinceLastPurchase ?? 0) 天没买，"
                  + "平常 \(String(format: "%.0f", product.averageIntervalDays ?? 0)) 天一次")
        }
    }
}
print("")
