import Foundation

/// 票面根本没印小费，模型却报了一个 `tipMinor` —— 把它清掉。
///
/// 起因是一张 Costco 小票：透视没矫正干净导致价格列串行，三个商品的价格被
/// 隔壁行抢走，模型手里多出一笔对不上的钱，就塞进了 `tipMinor`（$2.40）。
/// 一张印着 `TAX 0.00` 的仓储超市小票不可能有小费。
///
/// **为什么这是个必须修的问题**：串行本身要靠图像 dewarp 才能根治，
/// 但小费桶把「对不上的钱」伪装成了一个合理字段——它会被当作真实小费
/// 按比例分摊到每个人头上，而且账面还是平的，用户根本看不出错在哪。
/// 清掉之后总额对不上会直接暴露成 `totalMismatch`，校对页会标红。
/// **宁可显示对不上，也不要把窟窿藏进一个看着正常的字段。**
public enum PhantomTipRejector {
    /// 票面出现这些词才可能真有小费/服务费。
    ///
    /// 只认**票面印出来的**词，不认商家类型：连锁餐厅小票也可能不带小费行，
    /// 而咖啡馆的收据上确实会印 TIP。判据是纸面证据，不是猜。
    private static let tipKeywords = [
        "tip", "tips", "gratuity", "grat", "service charge", "svc chg", "svchg",
        "服务费", "小费", "茶位", "开台"
    ]

    /// 票面有没有小费/服务费的字样。
    public static func mentionsTip(in lines: [String]) -> Bool {
        let haystack = lines.map { $0.lowercased() }
        return haystack.contains { line in
            tipKeywords.contains { keyword in line.contains(keyword) }
        }
    }

    /// 票面没提小费就把 `tipMinor` 清零。
    ///
    /// 用户在校对页补录的小费走 `customTip`，不经过这里——那是明确的人工输入，
    /// 不该被一个基于 OCR 文本的启发式推翻。
    public static func rejectingPhantomTip(_ receipt: ParsedReceipt, ocrTextLines: [String]) -> ParsedReceipt {
        guard receipt.tipMinor > 0 else { return receipt }
        guard !mentionsTip(in: ocrTextLines) else { return receipt }

        var cleaned = receipt
        cleaned.tipMinor = 0
        // 这笔钱不是凭空消失，它本来就属于某个读丢了价格的商品。
        // 记进未归属行，校对页能把它显示出来让用户自己安置。
        let amount = Money(minorUnits: receipt.tipMinor, currency: receipt.currency).displayString
        cleaned.unassignedAmountLines.append("疑似误判为小费的金额 \(amount)")
        return cleaned
    }
}
