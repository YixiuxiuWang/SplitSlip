import Foundation
import Observation
import ReceiptSplitterCore

@Observable
final class ReceiptReviewViewModel {
    enum SummaryField: Equatable, Hashable {
        case discount
        case tax
        case tip
        case total

        var title: String {
            switch self {
            case .discount:
                return "优惠 / Coupon"
            case .tax:
                return "税费"
            case .tip:
                // 票面上印出来的那笔（服务费、CRV 押金……）。用户额外补的小费在
                // 下面的小费卡片里，两者分开填，免得对账时互相打架。
                return "票面小费/费用"
            case .total:
                return "总额"
            }
        }

        var isEmphasized: Bool {
            self == .total
        }
    }

    /// 补录小费的两种给法。按比例＝跟着账单金额走；按金额＝"这顿我给 20 块"，
    /// 定住不动。两者平级，不是主次关系。
    enum TipEntryMode: Hashable {
        case percent
        case amount
    }

    static let summaryFieldsInDisplayOrder: [SummaryField] = [.discount, .tax, .tip, .total]

    var parsedReceipt: ParsedReceipt
    /// 补录小费的计算基数。没设小费之前它只是个 UI 选项，设了以后写进 customTip。
    private(set) var tipBase: TipBase = .preTax
    /// 当前用哪种给法录小费。`customTip.basisPoints` 有值就是按比例。
    private(set) var tipMode: TipEntryMode = .percent
    private var itemRowIDs: [UUID]
    /// 价格列里"框宽和字符数对不上"的原始 OCR 行——OCR 框住了完整墨迹却少读了
    /// 字符（`3.59` 只读出 `59`）。开销只有一次几何扫描，构造时算好即可。
    private let droppedCharacterRowTexts: Set<String>
    /// 记住"这家店该归哪一类"。可注入，测试里不碰 UserDefaults。
    private let recordUserCategoryChoice: @Sendable (ReceiptCategory, String) -> Void

    init(
        parsedReceipt: ParsedReceipt,
        ocrLayout: OCRLayout? = nil,
        desktopChecked: Bool = false,
        recordUserCategoryChoice: @escaping @Sendable (ReceiptCategory, String) -> Void = ReceiptReviewViewModel.defaultCategoryChoiceRecorder
    ) {
        self.parsedReceipt = desktopChecked ? parsedReceipt : Self.localizedReceipt(parsedReceipt)
        self.tipBase = parsedReceipt.customTip?.base ?? .preTax
        self.tipMode = Self.entryMode(for: parsedReceipt.customTip)
        self.itemRowIDs = parsedReceipt.items.map { _ in UUID() }
        self.droppedCharacterRowTexts = ocrLayout
            .map { SuspectAmountDetector.rowTextsWithDroppedAmountCharacters(in: $0) } ?? []
        self.recordUserCategoryChoice = recordUserCategoryChoice
    }

    static let defaultCategoryChoiceRecorder: @Sendable (ReceiptCategory, String) -> Void = { category, merchantName in
        ReceiptCategoryResolver(
            classifier: DeepSeekReceiptCategoryClassifier(apiKey: ""),
            memory: UserDefaultsMerchantCategoryMemory()
        ).rememberUserChoice(category, merchantName: merchantName)
    }

    init(receipt: Receipt, items: [ReceiptItem]) {
        // 补录的小费已经并进了 tipMinor / rawTotalMinor，这里再拆回去，
        // 好让校对页显示的是票面数字，小费卡片显示的是补录的那笔。
        let customTipMinor = receipt.customTip?.amountMinor ?? 0
        self.parsedReceipt = ParsedReceipt(
            merchantName: receipt.merchantName,
            dateISO8601: Self.isoDateFormatter.string(from: receipt.date),
            currency: receipt.currency,
            items: items.map { item in
                ParsedReceiptItem(
                    name: ReceiptItemNameLocalizer.displayName(for: item.name, sourceLine: item.sourceLineReference),
                    quantity: item.quantity,
                    amountMinor: item.amountMinor,
                    sourceLine: item.sourceLineReference ?? item.name,
                    isTaxable: item.taxMinor > 0,
                    taxMinor: item.taxMinor,
                    crvMinor: item.crvMinor,
                    weight: item.weight
                )
            },
            taxMinor: receipt.taxMinor,
            tipMinor: receipt.tipMinor - customTipMinor,
            discountMinor: receipt.discountMinor,
            totalMinor: receipt.rawTotalMinor - customTipMinor,
            unassignedAmountLines: [],
            category: receipt.category,
            customTip: receipt.customTip,
            rawTextLines: receipt.rawTextLines
        )
        self.tipBase = receipt.customTip?.base ?? .preTax
        self.tipMode = Self.entryMode(for: receipt.customTip)
        // 行身份直接沿用原项目的 id：编辑已入账的小票时，保存那一步要靠它把每一行
        // 认回原来的项目（连同承担人）。用新造的 UUID 就只能按下标配对，删掉中间某
        // 项以后后面的行会整体错位，把钱记到别人头上。
        self.itemRowIDs = items.map(\.id)
        // 已入账的历史小票走这条路径，几何判定只服务于刚扫描出来的票。
        self.droppedCharacterRowTexts = []
        self.recordUserCategoryChoice = Self.defaultCategoryChoiceRecorder
    }

    var itemRowIdentifiers: [UUID] {
        itemRowIDs
    }

    var validationIssues: [ParsedReceiptValidationIssue] {
        ParsedReceiptValidator.validate(parsedReceipt)
    }

    var isValid: Bool {
        validationIssues.isEmpty
    }

    var validationMessage: String? {
        for issue in validationIssues {
            if case let .totalMismatch(expectedMinor, actualMinor) = issue {
                let diff = abs(actualMinor - expectedMinor)
                return "总额差 \(Money(minorUnits: diff, currency: parsedReceipt.currency).displayString)"
            }
        }
        return validationIssues.compactMap(message(for:)).first
    }

    var validationDetailMessage: String? {
        for issue in validationIssues {
            if case .totalMismatch = issue {
                return mismatchBreakdownText()
            }
        }
        return nil
    }

    /// 对账等式只写真正有数的项。优惠/税费/小费为 0 时占半行却零信息量，
    /// 有诊断价值的是「项目」和「总额」这两个对不上的数。
    private func mismatchBreakdownText() -> String {
        let itemTotal = parsedReceipt.items.reduce(0) { $0 + $1.amountMinor }
        var terms: [(op: String, text: String)] = [("", "项目 \(moneyText(itemTotal))")]
        if parsedReceipt.discountMinor != 0 {
            terms.append(("-", "优惠 \(moneyText(parsedReceipt.discountMinor))"))
        }
        if parsedReceipt.taxMinor != 0 {
            terms.append(("+", "税费 \(moneyText(parsedReceipt.taxMinor))"))
        }
        if parsedReceipt.tipMinor != 0 {
            terms.append(("+", "票面小费/费用 \(moneyText(parsedReceipt.tipMinor))"))
        }
        let totalText = "总额 \(moneyText(parsedReceipt.totalMinor))"
        guard terms.count > 1 else {
            return "\(terms[0].text)，\(totalText)"
        }
        let expected = itemTotal + parsedReceipt.taxMinor + parsedReceipt.tipMinor - parsedReceipt.discountMinor
        var equation = terms[0].text
        for term in terms.dropFirst() {
            equation += " \(term.op) \(term.text)"
        }
        return "\(equation) = \(moneyText(expected))，\(totalText)"
    }

    var hasTotalMismatch: Bool {
        validationIssues.contains { if case .totalMismatch = $0 { return true } else { return false } }
    }

    /// 合计与总额对不上时，把"读不出来"和"读错了"的项目都挑出来：既包括金额为 0
    /// 的整格漏识，也包括淡墨小票上被首位数字缺失坑到的项（价格丢了以后金额取自
    /// 商品名的规格数字，或整数位没印出来）。判定逻辑在 Core，平账时一律不打扰。
    private func suspectReasons(at index: Int) -> [SuspectAmountReason] {
        guard parsedReceipt.items.indices.contains(index) else { return [] }
        return SuspectAmountDetector.reasons(
            for: parsedReceipt.items[index],
            isReceiptReconciled: !hasTotalMismatch,
            droppedCharacterRowTexts: droppedCharacterRowTexts
        )
    }

    func isItemAmountSuspect(at index: Int) -> Bool {
        !suspectReasons(at: index).isEmpty
    }

    /// 每一项的具体可疑原因，直接告诉用户这个数为什么不可信。
    func itemSuspectReasonText(at index: Int) -> String? {
        guard let reason = suspectReasons(at: index).first else { return nil }
        switch reason {
        case .missingAmount:
            return "价格没读出来，请照小票补填"
        case .sizeNumberAsAmount:
            return "这是商品名里的规格数字，不是价格，请照小票补填"
        case .missingLeadingDigit:
            return "首位数字疑似没印清，请核对整数位"
        case .droppedAmountCharacters:
            return "这个金额少读了字符（票面比读到的宽），请照小票核对"
        }
    }

    private var suspiciousItemCount: Int {
        parsedReceipt.items.indices.filter { !suspectReasons(at: $0).isEmpty }.count
    }

    /// 对账没过时的下一步提示——把"差多少"变成"该去改哪"。
    var reconciliationHint: String? {
        guard hasTotalMismatch else { return nil }
        if suspiciousItemCount > 0 {
            return "⚠️ 已标红 \(suspiciousItemCount) 项可疑金额（淡墨小票常把价格首位印虚），请照小票补填；改完若仍对不上，再逐项核对其余金额。"
        }
        if !parsedReceipt.unassignedAmountLines.isEmpty {
            return "没有标红的项目。下面还有未归类的金额行，点进去补成项目或忽略——差的钱常常在那里。"
        }
        return "没有标红的项目。差的钱可能是漏掉的一行，或汇总里的税费/优惠，对照小票从上往下核。"
    }

    func amountText(for minorUnits: Int) -> String {
        let absoluteMinorUnits = abs(minorUnits)
        let major = absoluteMinorUnits / 100
        let minor = absoluteMinorUnits % 100
        let sign = minorUnits < 0 ? "-" : ""
        return "\(sign)\(major).\(minor < 10 ? "0\(minor)" : "\(minor)")"
    }

    private func moneyText(_ minorUnits: Int) -> String {
        Money(minorUnits: minorUnits, currency: parsedReceipt.currency).displayString
    }

    func amountText(for field: SummaryField) -> String {
        switch field {
        case .discount:
            return amountText(for: parsedReceipt.discountMinor)
        case .tax:
            return amountText(for: parsedReceipt.taxMinor)
        case .tip:
            return amountText(for: parsedReceipt.tipMinor)
        case .total:
            return amountText(for: parsedReceipt.totalMinor)
        }
    }

    func updateSummaryAmount(_ field: SummaryField, text: String) {
        switch field {
        case .discount:
            updateDiscountAmount(text: text)
        case .tax:
            updateTaxAmount(text: text)
        case .tip:
            updateTipAmount(text: text)
        case .total:
            updateTotalAmount(text: text)
        }
    }

    func itemIcon(at index: Int) -> String {
        guard parsedReceipt.items.indices.contains(index) else { return "🛒" }
        let item = parsedReceipt.items[index]
        return ItemIconProvider.icon(forName: item.name, sourceLine: item.sourceLine)
    }

    func itemName(at index: Int) -> String {
        guard parsedReceipt.items.indices.contains(index) else { return "" }
        return parsedReceipt.items[index].name
    }

    func itemSourceLine(at index: Int) -> String {
        guard parsedReceipt.items.indices.contains(index) else { return "" }
        return parsedReceipt.items[index].sourceLine
    }

    func itemAmountMinor(at index: Int) -> Int {
        guard parsedReceipt.items.indices.contains(index) else { return 0 }
        return parsedReceipt.items[index].amountMinor
    }

    /// "含税 $0.47 · CRV $0.05" tag for an item, or nil when neither applies. The
    /// amounts are already part of the item's price; the tag just shows the breakdown.
    func itemTaxCRVTag(at index: Int) -> String? {
        guard parsedReceipt.items.indices.contains(index) else { return nil }
        let item = parsedReceipt.items[index]
        var parts: [String] = []
        if item.taxMinor > 0 { parts.append("含税 \(moneyText(item.taxMinor))") }
        if item.crvMinor > 0 { parts.append("CRV \(moneyText(item.crvMinor))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func updateItemName(at index: Int, text: String) {
        guard parsedReceipt.items.indices.contains(index) else { return }
        parsedReceipt.items[index].name = text
    }

    func updateItemAmount(at index: Int, text: String) {
        guard parsedReceipt.items.indices.contains(index), let amountMinor = Self.parseMinorUnits(from: text) else { return }
        guard amountMinor != parsedReceipt.items[index].amountMinor else { return }
        parsedReceipt.items[index].amountMinor = amountMinor
        // The tax/CRV breakdown described the old amount; a manual override
        // invalidates it, so drop the tag rather than show stale numbers.
        parsedReceipt.items[index].taxMinor = 0
        parsedReceipt.items[index].crvMinor = 0
        parsedReceipt.items[index].isTaxable = false
        recomputePercentageTip()
    }

    /// 用户是不是亲手动过分类下拉框。只有动过才值得记成"这家店就是这一类"——
    /// 存盘时回头比对建议值是不可靠的：那时 OCR 行已经拿不到、商品名也被翻译过了，
    /// 重算出来的建议和当初不同源，会把模型的猜测误判成用户纠正、写成不可覆盖的记录。
    private(set) var didUserPickCategory = false

    /// 用户在下拉框里亲手选了分类。
    ///
    /// 这里**不落盘**：商家名往往还是 OCR 的原文（"COSTCO WHOLESALE #143"），用户
    /// 通常是改完分类才回头去改商家名的。此刻写记忆会把整个 Costco 的采购都钉在
    /// 这一次美食广场的分类上。等这张票真正入账、商家名定下来了再记。
    func selectCategory(_ category: ReceiptCategory) {
        guard category != parsedReceipt.category else { return }
        parsedReceipt.category = category
        didUserPickCategory = true
    }

    /// 入账那一刻调用，用最终的商家名记住用户的选择。没动过下拉框就什么都不做，
    /// 中途放弃这张票也不会留下记录。
    func commitUserCategoryChoiceIfNeeded() {
        guard didUserPickCategory, let category = parsedReceipt.category else { return }
        recordUserCategoryChoice(category, parsedReceipt.merchantName)
    }

    // MARK: - 补录小费

    /// 餐厅小费一般手写在签购单上、印不进小票，所以这里让用户补一笔：选百分比或
    /// 直接填金额。它不进票面对账（`totalMinor` 保持票面数字），而是加在实付合计
    /// 上，最终连同税费一起按各人消费比例分摊。
    var customTipMinor: Int {
        parsedReceipt.customTipMinor
    }

    var selectedTipBasisPoints: Int? {
        parsedReceipt.customTip?.basisPoints
    }

    var tipBaseMinor: Int {
        parsedReceipt.tipBaseMinor(for: tipBase)
    }

    /// 票面总额 + 补录小费，也就是这顿饭实际要分掉的钱。
    var payableTotalMinor: Int {
        parsedReceipt.payableTotalMinor
    }

    var tipPresetBasisPoints: [Int] {
        TipCalculator.presetBasisPoints
    }

    func tipPresetTitle(_ basisPoints: Int) -> String {
        TipCalculator.percentText(basisPoints: basisPoints) ?? "\(basisPoints)"
    }

    /// "这顿我给 20 块"——和百分比档位平级的快捷金额。
    var tipPresetAmountsMinor: [Int] {
        TipCalculator.presetAmountsMinor(for: parsedReceipt.currency)
    }

    /// 档位按钮上的紧凑写法："$20"，带零头才写成 "$12.50"。
    func tipAmountTitle(_ minorUnits: Int) -> String {
        guard minorUnits % 100 == 0 else {
            return Money(minorUnits: minorUnits, currency: parsedReceipt.currency).displayString
        }
        return "\(parsedReceipt.currency.symbol)\(minorUnits / 100)"
    }

    /// 没给小费——"不给"档位高亮时就是这个状态。
    var isNoTipSelected: Bool {
        parsedReceipt.customTip == nil
    }

    func isTipPercentSelected(_ basisPoints: Int) -> Bool {
        selectedTipBasisPoints == basisPoints
    }

    func isTipAmountSelected(_ minorUnits: Int) -> Bool {
        parsedReceipt.customTip != nil && selectedTipBasisPoints == nil && customTipMinor == minorUnits
    }

    /// 直接选一个整数金额；nil 表示不给。
    func selectTipAmount(_ minorUnits: Int?) {
        tipMode = .amount
        guard let minorUnits, minorUnits > 0 else {
            parsedReceipt.customTip = nil
            return
        }
        parsedReceipt.customTip = CustomTip(
            amountMinor: TipCalculator.clampedTipMinor(minorUnits),
            basisPoints: nil,
            base: tipBase
        )
    }

    /// 切换给法时钱一分都不能变：比例 → 金额把当前算出的数额定住；金额 → 比例
    /// 反推出等价百分比，但金额沿用原值（不按比例回算，否则 $20 会变成 $20.01）。
    func setTipMode(_ mode: TipEntryMode) {
        guard mode != tipMode else { return }
        guard let tip = parsedReceipt.customTip else {
            tipMode = mode
            return
        }

        switch mode {
        case .amount:
            tipMode = .amount
            guard tip.basisPoints != nil else { return }
            parsedReceipt.customTip = CustomTip(amountMinor: tip.amountMinor, basisPoints: nil, base: tipBase)
        case .percent:
            guard tip.basisPoints == nil else {
                tipMode = .percent
                return
            }
            // 空票（基数为 0）反推不出比例。这种情况下**不切**：切过去以后比例
            // 面板会一个档位都不高亮、比例框空着，钱却还挂在实付合计里，而
            // `guard mode != tipMode` 又会挡住再切回来——那笔钱就永远搁浅了。
            guard let basisPoints = TipCalculator.impliedBasisPoints(
                tipMinor: tip.amountMinor,
                baseMinor: tipBaseMinor
            ) else { return }
            tipMode = .percent
            parsedReceipt.customTip = CustomTip(
                amountMinor: tip.amountMinor,
                basisPoints: basisPoints,
                base: tipBase
            )
        }
    }

    private static func entryMode(for customTip: CustomTip?) -> TipEntryMode {
        guard let customTip else { return .percent }
        return customTip.basisPoints == nil ? .amount : .percent
    }

    var tipBaseTitle: String {
        tipBase == .postTax ? "税后总额" : "税前小计"
    }

    /// "税前小计 $86.40 × 20% = $17.28"——把算式摊开，省得用户自己验算。
    var tipFormulaText: String? {
        guard let basisPoints = selectedTipBasisPoints,
              let percentText = TipCalculator.percentText(basisPoints: basisPoints) else { return nil }
        return "\(tipBaseTitle) \(moneyText(tipBaseMinor)) × \(percentText) = \(moneyText(customTipMinor))"
    }

    var customTipAmountText: String {
        amountText(for: customTipMinor)
    }

    /// 选百分比档位；传 nil 表示"不给小费"，直接清掉这笔。
    func selectTipBasisPoints(_ basisPoints: Int?) {
        tipMode = .percent
        guard let basisPoints, basisPoints > 0 else {
            parsedReceipt.customTip = nil
            return
        }
        let clamped = TipCalculator.clampedBasisPoints(basisPoints)
        parsedReceipt.customTip = CustomTip(
            amountMinor: TipCalculator.tipMinor(baseMinor: tipBaseMinor, basisPoints: clamped),
            basisPoints: clamped,
            base: tipBase
        )
    }

    /// 自定义比例，"17.5" → 17.5%。
    func updateCustomTipPercent(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "%", with: "")
        guard !trimmed.isEmpty else {
            parsedReceipt.customTip = nil
            return
        }
        // 百分数和金额都是"两位小数"，解析逻辑完全一样：17.5 → 1750 基点。
        guard let basisPoints = Self.parseMinorUnits(from: trimmed), basisPoints >= 0 else { return }
        selectTipBasisPoints(basisPoints == 0 ? nil : basisPoints)
    }

    /// 输入框里显示的比例："20"、"17.5"——不补零，免得看着像金额。
    var customTipPercentText: String {
        guard let percentText = TipCalculator.percentText(basisPoints: selectedTipBasisPoints) else { return "" }
        return String(percentText.dropLast())
    }

    /// 直接输金额，之后这笔小费不再跟着项目金额变。
    func updateCustomTipAmount(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            selectTipAmount(nil)
            return
        }
        guard let amountMinor = Self.parseMinorUnits(from: trimmed), amountMinor >= 0 else { return }
        selectTipAmount(amountMinor == 0 ? nil : amountMinor)
    }

    func setTipBase(_ base: TipBase) {
        guard base != tipBase else { return }
        tipBase = base
        recomputePercentageTip()
    }

    /// 项目/税/优惠改了以后，按百分比算的小费要跟着走；手填的金额则原样保留。
    private func recomputePercentageTip() {
        guard var tip = parsedReceipt.customTip else { return }
        tip.base = tipBase
        if let basisPoints = tip.basisPoints {
            tip.amountMinor = TipCalculator.tipMinor(baseMinor: tipBaseMinor, basisPoints: basisPoints)
        }
        parsedReceipt.customTip = tip
    }

    func updateTaxAmount(text: String) {
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return }
        parsedReceipt.taxMinor = amountMinor
        recomputePercentageTip()
    }

    func updateTipAmount(text: String) {
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return }
        parsedReceipt.tipMinor = amountMinor
    }

    func updateDiscountAmount(text: String) {
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return }
        parsedReceipt.discountMinor = amountMinor
        recomputePercentageTip()
    }

    func updateTotalAmount(text: String) {
        guard let amountMinor = Self.parseMinorUnits(from: text), amountMinor >= 0 else { return }
        parsedReceipt.totalMinor = amountMinor
    }

    func addItem() {
        parsedReceipt.items.append(
            ParsedReceiptItem(
                name: "新项目",
                quantity: 1,
                amountMinor: 0,
                sourceLine: "manual review item"
            )
        )
        itemRowIDs.append(UUID())
    }

    func removeItem(at index: Int) {
        guard parsedReceipt.items.indices.contains(index) else { return }
        parsedReceipt.items.remove(at: index)
        if itemRowIDs.indices.contains(index) {
            itemRowIDs.remove(at: index)
        }
        recomputePercentageTip()
    }

    func convertUnassignedLineToItem(at index: Int) {
        guard parsedReceipt.unassignedAmountLines.indices.contains(index) else { return }
        let line = parsedReceipt.unassignedAmountLines.remove(at: index)
        let extracted = Self.extractAmount(fromLine: line)
        parsedReceipt.items.append(
            ParsedReceiptItem(
                name: ReceiptItemNameLocalizer.displayName(for: extracted.name.isEmpty ? line : extracted.name, sourceLine: line),
                quantity: 1,
                amountMinor: extracted.amountMinor ?? 0,
                sourceLine: line
            )
        )
        itemRowIDs.append(UUID())
        recomputePercentageTip()
    }

    func ignoreUnassignedLine(at index: Int) {
        guard parsedReceipt.unassignedAmountLines.indices.contains(index) else { return }
        parsedReceipt.unassignedAmountLines.remove(at: index)
    }

    /// Pulls the trailing monetary value out of an OCR line so the converted
    /// item starts with a sensible amount instead of always zero.
    /// 末尾的裸小数（".59"）必须能匹配：淡墨小票会把价格首位印虚，OCR 只读到
    /// ".59"。旧正则强制要求整数位，会退而匹配末尾的 "59" 并算成 $59.00——一个
    /// 比漏识更糟的静默错值。
    static func extractAmount(fromLine line: String) -> (name: String, amountMinor: Int?) {
        guard let regex = try? NSRegularExpression(pattern: #"[-]?[$¥￥]?\s*(?:(?:\d{1,3}(?:,\d{3})*|\d+)(?:\.\d{1,2})?|\.\d{1,2})\s*$"#) else {
            return (line.trimmingCharacters(in: .whitespaces), nil)
        }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let matchRange = Range(match.range, in: line) else {
            return (line.trimmingCharacters(in: .whitespaces), nil)
        }

        let amountText = String(line[matchRange])
        let name = String(line[..<matchRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let amountMinor = parseMinorUnits(from: amountText).flatMap { $0 >= 0 ? $0 : nil }
        return (name, amountMinor)
    }

    private func message(for issue: ParsedReceiptValidationIssue) -> String? {
        switch issue {
        case .emptyItems:
            return nil
        case .totalMismatch:
            return nil
        case let .negativeAmount(field):
            return "金额不能为负数：\(displayLabel(forNegativeAmountField: field))"
        case let .nonPositiveQuantity(itemName):
            return "项目数量需要大于 0：\(itemName)"
        }
    }

    private func displayLabel(forNegativeAmountField field: String) -> String {
        switch field {
        case "totalMinor":
            return "总额"
        case "taxMinor":
            return "税费"
        case "tipMinor":
            return "票面小费/费用"
        case "customTipMinor":
            return "小费"
        case "discountMinor":
            return "折扣"
        default:
            return itemName(forNegativeAmountField: field) ?? field
        }
    }

    private func itemName(forNegativeAmountField field: String) -> String? {
        guard field.hasPrefix("items[") else { return nil }
        guard let closingBracket = field.firstIndex(of: "]") else { return nil }

        let indexStart = field.index(field.startIndex, offsetBy: "items[".count)
        let indexText = field[indexStart..<closingBracket]
        guard let index = Int(indexText), parsedReceipt.items.indices.contains(index) else { return nil }
        return parsedReceipt.items[index].name
    }

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func parseMinorUnits(from text: String) -> Int? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")

        guard !normalized.isEmpty else { return nil }
        let isNegative = normalized.hasPrefix("-")
        let numberText = isNegative ? String(normalized.dropFirst()) : normalized
        guard !numberText.isEmpty else { return nil }

        let parts = numberText.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let wholePart = String(parts[0])
        let fractionPart = parts.count == 2 ? String(parts[1]) : ""
        guard wholePart.isEmpty || wholePart.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else { return nil }
        guard fractionPart.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) == nil else { return nil }
        guard fractionPart.count <= 2 else { return nil }

        let whole = wholePart.isEmpty ? 0 : Int(wholePart)
        guard let whole else { return nil }
        let paddedFraction = fractionPart.padding(toLength: 2, withPad: "0", startingAt: 0)
        let minor = paddedFraction.isEmpty ? 0 : Int(paddedFraction)
        guard let minor else { return nil }
        guard whole <= (Int.max - minor) / 100 else { return nil }

        let result = whole * 100 + minor
        return isNegative ? -result : result
    }

    private static func localizedReceipt(_ receipt: ParsedReceipt) -> ParsedReceipt {
        var localized = receipt
        // Mutate in place — rebuilding the item here would silently reset the
        // fields this pass doesn't know about (isTaxable/taxMinor/crvMinor).
        localized.items = receipt.items.map { item in
            var localizedItem = item
            localizedItem.name = ReceiptItemNameLocalizer.displayName(for: item.name, sourceLine: item.sourceLine)
            return localizedItem
        }
        return localized
    }
}

/// 商品名 → emoji + 大类。英文整词匹配（防止 STEAK 命中 tea 这类子串误伤），
/// 中文子串匹配；表按"具体 → 泛化"排序，先命中先用（如 鸡蛋 在 鸡 之前、
/// 椰子水 在 水 之前、牛香蕉腱 在 香蕉 之前）。
///
/// 大类只来自这张词表。模型缓存的 emoji 可以当图标，但不能当分类——
/// 猜错类比不分类更糟，认不出就进「其他」。
enum PantryFoodKind: Int, CaseIterable, Sendable {
    case meat
    case vegetable
    case fruit
    case dairy
    case staple
    case drink
    case condiment
}

struct ItemClassification: Equatable, Sendable {
    var emoji: String
    /// `nil` = 词表没认出来，界面进「其他」。
    var kind: PantryFoodKind?
}

enum ItemIconProvider {
    /// 词表落空时的二级来源：翻译服务缓存里模型为该商品选的 emoji。
    /// 可注入便于测试；默认读本机翻译缓存。
    nonisolated(unsafe) static var cachedIconLookup: @Sendable (String) -> String? = { normalizedName in
        UserDefaultsReceiptItemTranslationCache().translation(forNormalizedName: normalizedName)?.icon
    }

    static func icon(for text: String) -> String {
        classification(for: text).emoji
    }

    /// 优先级：内置词表 → 模型 emoji 缓存（按译名/原名查）→ 🛒
    /// 后两级只给图标，不给大类。
    static func icon(forName name: String, sourceLine: String?) -> String {
        classification(forName: name, sourceLine: sourceLine).emoji
    }

    static func classification(forName name: String, sourceLine: String?) -> ItemClassification {
        classification(for: "\(name) \(sourceLine ?? "")", nameForCache: name)
    }

    static func classification(for text: String) -> ItemClassification {
        classification(for: text, nameForCache: text)
    }

    private static func classification(for text: String, nameForCache: String) -> ItemClassification {
        if let hit = keywordHit(for: text) {
            return ItemClassification(emoji: hit.emoji, kind: hit.kind)
        }
        let trimmedName = nameForCache.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty,
           let cached = cachedIconLookup(ReceiptItemTranslationService.normalizedKey(trimmedName)),
           !cached.isEmpty {
            return ItemClassification(emoji: cached, kind: nil)
        }
        return ItemClassification(emoji: "🛒", kind: nil)
    }

    private static func keywordHit(for text: String) -> (emoji: String, kind: PantryFoodKind?)? {
        let normalized = text.lowercased()
        for entry in table {
            if entry.zh.contains(where: { normalized.contains($0) }) {
                return (entry.emoji, entry.kind)
            }
            if entry.en.contains(where: { containsWord($0, in: normalized) }) {
                return (entry.emoji, entry.kind)
            }
        }
        return nil
    }

    private struct Entry {
        let emoji: String
        let kind: PantryFoodKind?
        let en: [String]
        let zh: [String]

        init(_ emoji: String, _ kind: PantryFoodKind? = nil, en: [String] = [], zh: [String] = []) {
            self.emoji = emoji
            self.kind = kind
            self.en = en
            self.zh = zh
        }
    }

    private static let table: [Entry] = [
        // 牛腱商品名带「香蕉」，必须先于水果香蕉。
        Entry("🥩", .meat, en: ["banana shank"], zh: ["牛香蕉腱", "牛腱"]),
        // 具体饮品（必须先于 茶/水 等泛词）
        Entry("🧋", .drink, en: ["boba", "milk tea"], zh: ["奶茶"]),
        Entry("🥥", .drink, en: ["coconut", "coco"], zh: ["椰子", "椰汁", "椰青"]),
        Entry("☕️", .drink, en: ["coffee", "latte", "espresso", "americano", "cappuccino", "mocha"], zh: ["咖啡", "拿铁"]),
        // 具体水果（先于泛化的 fruit/水果）
        Entry("🫐", .fruit, en: ["blueberry", "blueberries"], zh: ["蓝莓"]),
        Entry("🍌", .fruit, en: ["banana", "bananas"], zh: ["香蕉"]),
        Entry("🍓", .fruit, en: ["strawberry", "strawberries"], zh: ["草莓"]),
        Entry("🍇", .fruit, en: ["grape", "grapes"], zh: ["葡萄", "提子"]),
        Entry("🍊", .fruit, en: ["orange", "mandarin", "tangerine", "citrus"], zh: ["橙", "橘", "柑"]),
        Entry("🍉", .fruit, en: ["watermelon"], zh: ["西瓜"]),
        Entry("🍑", .fruit, en: ["peach"], zh: ["桃"]),
        Entry("🥭", .fruit, en: ["mango"], zh: ["芒果"]),
        Entry("🍍", .fruit, en: ["pineapple"], zh: ["菠萝", "凤梨"]),
        Entry("🥑", .fruit, en: ["avocado"], zh: ["牛油果"]),
        Entry("🍋", .fruit, en: ["lemon", "lime"], zh: ["柠檬"]),
        // 甜点要先于 蛋（蛋糕≠鸡蛋）。甜点不是主食，不硬塞。
        Entry("🍰", en: ["cake", "cookie", "dessert", "pastry", "donut", "ice cream"], zh: ["蛋糕", "甜点", "饼干", "甜甜圈", "冰淇淋", "雪糕"]),
        Entry("🥚", .dairy, en: ["egg", "eggs"], zh: ["鸡蛋", "鸭蛋", "皮蛋", "蛋"]),
        // 面包先于 面（面包≠面条）
        Entry("🍞", .staple, en: ["bread", "baguette", "croissant", "bun"], zh: ["面包", "吐司", "可颂"]),
        Entry("🥪", .staple, en: ["sandwich", "sub", "toast", "bagel"], zh: ["三明治"]),
        Entry("🍔", .staple, en: ["burger", "hamburger", "cheeseburger"], zh: ["汉堡"]),
        Entry("🍕", .staple, en: ["pizza"], zh: ["披萨", "比萨"]),
        // 饺子包子先于 水
        Entry("🥟", .staple, en: ["dumpling", "dumplings", "wonton", "potsticker"], zh: ["饺子", "水饺", "包子", "馄饨", "小笼包", "锅贴"]),
        Entry("🍜", .staple, en: ["noodle", "noodles", "ramen", "pho", "pasta", "spaghetti", "udon"], zh: ["面条", "拉面", "米粉", "河粉", "面"]),
        Entry("🍚", .staple, en: ["rice"], zh: ["米饭", "大米", "饭"]),
        // 肉类（整词匹配后 steak 不会再命中 tea）
        Entry("🥩", .meat, en: ["beef", "steak", "chuck", "pork", "loin", "rib", "ribs", "lamb", "brisket", "shank", "bacon", "ham"], zh: ["牛肉", "牛排", "牛肩", "牛腩", "猪肉", "猪排", "里脊", "五花", "羊肉", "培根", "火腿", "肉"]),
        Entry("🍗", .meat, en: ["chicken", "wing", "wings", "turkey", "drumstick"], zh: ["鸡", "鸭", "鹅"]),
        Entry("🍣", .meat, en: ["fish", "salmon", "shrimp", "sushi", "crab", "tuna", "tilapia", "seafood"], zh: ["鱼", "虾", "蟹", "寿司", "三文鱼", "海鲜"]),
        Entry("🥛", .dairy, en: ["milk", "yogurt", "cream", "cheese", "butter"], zh: ["牛奶", "酸奶", "豆浆", "奶酪", "芝士", "黄油"]),
        Entry("🧈", .vegetable, en: ["tofu"], zh: ["豆腐"]),
        // 蔬菜
        Entry("🥦", .vegetable, en: ["broccoli", "cauliflower"], zh: ["西兰花", "花椰菜", "菜花"]),
        Entry("🥬", .vegetable, en: ["lettuce", "romaine", "spinach", "celery", "cabbage", "kale", "greens"], zh: ["生菜", "芹菜", "菠菜", "白菜", "青菜", "油菜", "韭菜", "香菜"]),
        Entry("🧅", .vegetable, en: ["onion", "shallot", "shallots", "scallion"], zh: ["洋葱", "葱"]),
        Entry("🧄", .vegetable, en: ["garlic"], zh: ["蒜"]),
        Entry("🥕", .vegetable, en: ["carrot", "carrots"], zh: ["胡萝卜"]),
        Entry("🥔", .vegetable, en: ["potato", "potatoes"], zh: ["土豆", "马铃薯", "红薯"]),
        Entry("🍅", .vegetable, en: ["tomato", "tomatoes"], zh: ["番茄", "西红柿"]),
        Entry("🌽", .vegetable, en: ["corn"], zh: ["玉米"]),
        Entry("🥒", .vegetable, en: ["cucumber", "zucchini"], zh: ["黄瓜", "西葫芦"]),
        Entry("🍄", .vegetable, en: ["mushroom", "mushrooms"], zh: ["蘑菇", "香菇", "金针菇", "菇"]),
        Entry("🫑", .vegetable, en: ["pepper", "peppers"], zh: ["青椒", "辣椒", "彩椒"]),
        Entry("🫛", .vegetable, en: ["bean", "beans", "edamame", "pea", "peas"], zh: ["法国豆", "四季豆", "豆角", "毛豆", "豌豆", "豆"]),
        Entry("🥗", .vegetable, en: ["salad"], zh: ["沙拉"]),
        Entry("🍎", .fruit, en: ["apple", "fruit"], zh: ["苹果", "水果"]),
        // 酒水饮料（水放最后兜底）
        Entry("🍺", .drink, en: ["beer", "wine", "vodka", "whiskey", "cocktail"], zh: ["啤酒", "红酒", "白酒", "清酒", "酒"]),
        Entry("🍵", .drink, en: ["tea", "green tea", "grn tea"], zh: ["绿茶", "红茶", "乌龙", "茶"]),
        Entry("🥤", .drink, en: ["soda", "cola", "juice", "drink", "sprite", "gatorade"], zh: ["饮料", "果汁", "可乐", "汽水", "气泡水"]),
        Entry("💧", .drink, en: ["water", "wtr"], zh: ["矿泉水", "纯净水", "水"]),
        // 调料。不写泛词「油」，避免误伤牛油果。
        Entry("🧂", .condiment, en: ["soy sauce", "vinegar", "seasoning", "sesame oil"], zh: ["酱油", "醋", "香油", "调料", "食盐", "白糖"]),
        // 日用品：有图标，但不属于食物大类。
        Entry("🧻", en: ["tissue", "paper towel", "toilet paper", "napkin"], zh: ["纸巾", "抽纸", "卷纸", "厨房纸"]),
        Entry("🧴", en: ["detergent", "soap", "shampoo", "lotion", "sanitizer"], zh: ["洗衣液", "洗发水", "沐浴露", "洗手液", "洗洁精"])
    ]

    private static func containsWord(_ keyword: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: keyword)
        let pattern = #"(^|[^a-z0-9])"# + escaped + #"([^a-z0-9]|$)"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}

enum ReceiptItemNameLocalizer {
    /// Chinese display names now come from ReceiptItemTranslationService; this
    /// only guards against blank names by falling back to the OCR source line.
    static func displayName(for name: String, sourceLine: String?) -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? (sourceLine ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : trimmedName
    }
}
