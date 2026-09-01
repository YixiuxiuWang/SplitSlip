import XCTest
@testable import ReceiptSplitterApp
@testable import ReceiptSplitterCore

/// 惰性副尺度的判据测试。
///
/// 核心不变量只有一条：**判据说"跳过"的时候，跑了副尺度也改不出任何东西。**
/// 所以这里不满足于"某某样本触发/不触发"，而是把 `MultiScaleAmountMerger` 拉进来
/// 一起跑——判据说跳过，就断言合并器对同一份基准结果 + 一批"对着干"的副尺度结果
/// 输出与基准逐字节相同。判据要是哪天松了，这条会先红。
final class LazyRepairScaleTriggerTests: XCTestCase {
    // MARK: - 造样本

    /// 一张合成小票：从上往下等距排的商品行，每行左边一个名字、右边一个价格。
    /// 价格传 nil 表示这一行价格列整格空着（基准漏读）。
    private static func receipt(
        prices: [String?],
        names: [String]? = nil,
        headerRows: [String] = [],
        footerRows: [String] = []
    ) -> [OCRLine] {
        let rowHeight = 0.02
        let pitch = 0.05
        let topY = 0.85
        var lines: [OCRLine] = []

        for (index, text) in headerRows.enumerated() {
            lines.append(nameLine(text, y: topY + pitch * Double(index + 1), height: rowHeight))
        }
        for (index, price) in prices.enumerated() {
            let y = topY - pitch * Double(index)
            let name = names?[index] ?? "ITEM \(index)"
            lines.append(nameLine(name, y: y, height: rowHeight))
            if let price {
                lines.append(priceLine(price, y: y, height: rowHeight))
            }
        }
        for (index, text) in footerRows.enumerated() {
            let y = topY - pitch * Double(prices.count + index)
            lines.append(nameLine(text, y: y, height: rowHeight))
        }
        return lines
    }

    private static func nameLine(_ text: String, y: Double, height: Double = 0.02) -> OCRLine {
        OCRLine(text: text, x: 0.08, y: y, width: 0.012 * Double(text.count), height: height)
    }

    /// 价格列 token：等宽字体，宽度随字符数走，好让几何判据（如果将来用得上）也合理。
    private static func priceLine(_ text: String, y: Double, height: Double = 0.02) -> OCRLine {
        OCRLine(text: text, x: 0.72, y: y, width: 0.012 * Double(text.count), height: height)
    }

    /// 对齐样本：覆盖合并器 / 判据复刻的形态、长度、空白、货币前缀边界。
    /// 不断言各自的 true/false，只断言两边逐个相同——期望值来自 Core 的真实实现。
    private static let alignmentTokenSamples: [String] = [
        "59", "E,99", ".59", "3.5", "3.599", "1234.56", "$12.34",
        "SUBTOTAL26.30", "0,49",
        "3.99", "$3.99", "126.30", "0.00", "$0,00", "3. 99",
        "", " ", "   ", "\n", "\t",
        "59 ", " 59", " 59 ", "\n59\n", " 3.99 ",
        "123456", "1234567", "12345678",
        "abcdefg", "abcdef1", "abcdef12",
        "$", "$$", "0", "1",
        "$12.345", "$123.45", "$$12.34", "12.34$",
        " 1234567", " 12345678",
        "SUBTOT1", "SUBTOTAL",
        "1.2.3.4", "1.2.3.45",
        "€5.00", "1000.00", "999.99", "$.99",
    ]

    // MARK: - 干净票：跳过

    func testCleanReceiptSkipsRepairScales() {
        let base = Self.receipt(prices: ["3.99", "2.99", "6.99", "3.59", "2.99", "0.49"])
        let verdict = OCRRepairScaleTrigger.verdict(forBaseLines: base)
        XCTAssertFalse(verdict.shouldRunRepairScales)
        XCTAssertEqual(verdict.reasons, [])
    }

    func testCleanReceiptWithHeaderAndFooterRowsStillSkips() {
        // 表头地址、页脚致谢天生没有价格，不能让它们把副尺度勾起来。
        let base = Self.receipt(
            prices: ["3.99", "2.99", "6.99", "3.59", "0.49"],
            headerRows: ["HAWAII SUPERMARKET", "120 E VALLEY BLVD"],
            footerRows: ["THANK YOU", "PLEASE COME AGAIN"]
        )
        XCTAssertFalse(OCRRepairScaleTrigger.verdict(forBaseLines: base).shouldRunRepairScales)
    }

    func testCurrencyPrefixedAndCommaDecimalAmountsCountAsWellFormed() {
        // 合并器把 "$3.99" 和 "0,49" 都当规范形态，判据不能比它更严。
        let base = Self.receipt(prices: ["$3.99", "2.99", "0,49", "3.59", "1.29"])
        XCTAssertFalse(OCRRepairScaleTrigger.verdict(forBaseLines: base).shouldRunRepairScales)
    }

    // MARK: - 脏票：补跑

    func testDroppedLeadingDigitTriggersRepairScales() {
        // 真实案例：3.59 的框宽和 3.99 一样，只吐出 "59"。
        let base = Self.receipt(prices: ["3.99", "2.99", "59", "3.59", "1.29"])
        let verdict = OCRRepairScaleTrigger.verdict(forBaseLines: base)
        XCTAssertTrue(verdict.shouldRunRepairScales)
        XCTAssertTrue(verdict.reasons.contains(.malformedAmountToken))
    }

    func testLetterConfusionTriggersRepairScales() {
        // 真实案例：6.99 读成 E,99（6→E）。
        let base = Self.receipt(prices: ["3.99", "2.99", "E,99", "3.59", "1.29"])
        XCTAssertTrue(OCRRepairScaleTrigger.verdict(forBaseLines: base).reasons.contains(.malformedAmountToken))
    }

    func testBareDecimalTriggersRepairScales() {
        let base = Self.receipt(prices: ["3.99", "2.99", ".59", "3.59", "1.29"])
        XCTAssertTrue(OCRRepairScaleTrigger.verdict(forBaseLines: base).reasons.contains(.malformedAmountToken))
    }

    /// **已放弃的一条判据，钉在这里免得有人好心加回来。**
    /// 基准把一行的价格整格漏了（合并器 insert 分支唯一能帮上忙的情形），判据**不管**。
    ///
    /// 曾经有过一条 `emptyPriceCell` 管它。拿 Great Wall 真机 dump 一量：价格列全读对的
    /// 对照组上它照样命中，因为价格块里天然有 21 行没有价格列 token——数量行
    /// `Qty 1 2/$3.00`、折扣行 `Qty Spl Disc. -$8.49`（折扣额印在 x≈0.40，不在价格列）、
    /// 按磅副行。那是小票版面本来的样子，几何上分不开"副行"和"价格被吞的商品行"。
    /// 留着它判据就恒真，惰性等于没做。理由与实测见 `OCRRepairScaleTrigger` 的文档注释。
    func testWhollyMissingPriceCellIsDeliberatelyNotCovered() {
        let base = Self.receipt(prices: ["3.99", "2.99", nil, "3.59", "2.99", "1.29"])
        XCTAssertFalse(
            OCRRepairScaleTrigger.verdict(forBaseLines: base).shouldRunRepairScales,
            "整格漏读是刻意不管的；要改这条先拿一批真实小票量触发率"
        )
    }

    /// 而这就是缺口的兜底：只要基准在那一格吐出了**任何**残缺 token，畸形判据就命中。
    /// 淡墨票记录在案的失效模式正是字符级残缺，不是整格无输出。
    func testPartialTokenAtTheEdgeOfTheBlockIsStillCaught() {
        let base = Self.receipt(prices: ["59", "2.99", "6.99", "3.59", "2.99", "1.29"])
        XCTAssertTrue(OCRRepairScaleTrigger.verdict(forBaseLines: base).reasons.contains(.malformedAmountToken))
    }

    // MARK: - 不误伤

    func testMalformedNumbersInTheNameColumnDoNotTrigger() {
        // 按磅副行 "0.64 LB @ $0.59/LB"、商品名里的规格数字都在左半边，
        // 合并器根本不碰它们，判据也不能因为它们补跑。
        var base = Self.receipt(prices: ["3.99", "2.99", "6.99", "3.59", "1.29"])
        base.append(Self.nameLine("0.64", y: 0.845))
        base.append(Self.nameLine("25.39 OZ", y: 0.795))
        base.append(Self.nameLine("59", y: 0.745))
        XCTAssertFalse(OCRRepairScaleTrigger.verdict(forBaseLines: base).shouldRunRepairScales)
    }

    /// 真机 dump 里量出来的假阳性：表头 "Rowland Heights,CA 91748" 的邮编落在票面
    /// 右半边，5 字符含数字不成形，判据（和合并器）都会把它当成待修的金额。
    /// 电话号码、票号、件数同理，而**真实小票的表头页脚几乎必然带这种数字**——
    /// 不把畸形判据限制在价格块附近，它就恒真，惰性副尺度等于没做。
    func testNumbersInTheHeaderAndFooterRightHalfDoNotTrigger() {
        var base = Self.receipt(prices: ["3.99", "2.99", "6.99", "3.59", "2.99", "1.29"])
        // 表头：邮编、电话，都在右半边，离首个价格 8 行开外。
        base.append(OCRLine(text: "91748", x: 0.64, y: 0.85 + 0.05 * 8, width: 0.06, height: 0.02))
        base.append(OCRLine(text: "854-2980", x: 0.60, y: 0.85 + 0.05 * 7, width: 0.09, height: 0.02))
        // 页脚：件数、票号。
        base.append(OCRLine(text: "16", x: 0.70, y: 0.85 - 0.05 * 12, width: 0.03, height: 0.02))
        base.append(OCRLine(text: "05", x: 0.70, y: 0.85 - 0.05 * 13, width: 0.03, height: 0.02))

        XCTAssertFalse(
            OCRRepairScaleTrigger.verdict(forBaseLines: base).shouldRunRepairScales,
            "表头页脚的数字把判据顶成恒真了"
        )
    }

    func testMalformedAmountJustOutsideThePriceBlockStillTriggers() {
        // 放宽的 3 行是给"块边上连着几件商品都读坏"留的余量，别把它收没了。
        var base = Self.receipt(prices: ["3.99", "2.99", "6.99", "3.59", "2.99", "1.29"])
        base.append(OCRLine(text: "59", x: 0.72, y: 0.85 + 0.05 * 2, width: 0.03, height: 0.02))
        XCTAssertTrue(OCRRepairScaleTrigger.verdict(forBaseLines: base).reasons.contains(.malformedAmountToken))
    }

    func testMalformedAmountsTriggerWhenThePriceBlockCannotBeLocated() {
        // 价格几乎全读坏、围不出价格块时，退回不设限的版本——宁可多跑。
        let base = Self.receipt(prices: ["59", "E,99", ".59", "8,8"])
        XCTAssertTrue(OCRRepairScaleTrigger.verdict(forBaseLines: base).reasons.contains(.malformedAmountToken))
    }

    func testLooksLikeAmountAttemptMatchesTheMerger() {
        for text in Self.alignmentTokenSamples {
            XCTAssertEqual(
                OCRRepairScaleTrigger.looksLikeAmountAttempt(text),
                MultiScaleAmountMerger.looksLikeAmountAttempt(text),
                "looksLikeAmountAttempt 与合并器不一致：\(text.debugDescription)"
            )
        }
    }

    func testCanonicalFormMatchesTheMergerDefinition() {
        for text in Self.alignmentTokenSamples {
            XCTAssertEqual(
                OCRRepairScaleTrigger.isCanonicalAmount(text),
                MultiScaleAmountMerger.canonicalAmount(text) != nil,
                "isCanonicalAmount 与合并器不一致：\(text.debugDescription)"
            )
        }
    }

    func testAmountColumnBoundaryMatchesTheMerger() {
        let threshold = MultiScaleAmountMerger.amountColumnMinX
        let xs: [Double] = [
            -0.1,
            0,
            0.4,
            0.45,
            threshold.nextDown,
            threshold,
            threshold.nextUp,
            0.72,
            1.0,
        ]
        for x in xs {
            let line = OCRLine(text: "59", x: x, y: 0.5, width: 0.05, height: 0.02)
            XCTAssertEqual(
                OCRRepairScaleTrigger.verdict(forBaseLines: [line]).shouldRunRepairScales,
                MultiScaleAmountMerger.isInAmountColumn(line),
                "价格列边界与合并器不一致：x=\(x) threshold=\(threshold)"
            )
        }
        XCTAssertFalse(
            MultiScaleAmountMerger.isInAmountColumn(OCRLine(text: "59", x: threshold, y: 0.5, width: 0.05, height: 0.02)),
            "x == amountColumnMinX 必须被排除（严格 >）"
        )
        XCTAssertFalse(
            MultiScaleAmountMerger.isInAmountColumn(OCRLine(text: "59", x: threshold.nextDown, y: 0.5, width: 0.05, height: 0.02)),
            "x == amountColumnMinX.nextDown 必须被排除（严格 >）"
        )
        XCTAssertTrue(
            MultiScaleAmountMerger.isInAmountColumn(OCRLine(text: "59", x: threshold.nextUp, y: 0.5, width: 0.05, height: 0.02)),
            "x == amountColumnMinX.nextUp 必须落入价格列（严格 >）"
        )
        XCTAssertFalse(
            OCRRepairScaleTrigger.verdict(forBaseLines: [
                OCRLine(text: "59", x: threshold, y: 0.5, width: 0.05, height: 0.02)
            ]).shouldRunRepairScales,
            "判据也必须用严格 >：x == threshold 不在价格列"
        )
        XCTAssertTrue(
            OCRRepairScaleTrigger.verdict(forBaseLines: [
                OCRLine(text: "59", x: threshold.nextUp, y: 0.5, width: 0.05, height: 0.02)
            ]).shouldRunRepairScales,
            "判据也必须用严格 >：x == threshold.nextUp 在价格列"
        )
    }

    // MARK: - 核心不变量：跳过 ⟹ 合并是空操作

    func testSkippedReceiptsAreUnchangedByTheMergerEvenWithAdversarialAlternates() {
        let cleanReceipts: [[OCRLine]] = [
            Self.receipt(prices: ["3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49"]),
            Self.receipt(
                prices: ["3.99", "2.99", "6.99", "3.59", "0.49"],
                headerRows: ["HAWAII SUPERMARKET", "120 E VALLEY BLVD"],
                footerRows: ["THANK YOU", "PLEASE COME AGAIN"]
            ),
            Self.receipt(prices: ["$3.99", "2.99", "0,49", "3.59", "1.29"]),
        ]

        for base in cleanReceipts {
            XCTAssertFalse(
                OCRRepairScaleTrigger.verdict(forBaseLines: base).shouldRunRepairScales,
                "样本本身要是脏的，这条不变量就没在测想测的东西"
            )
            // 「对着干」的副尺度：同一批行给出**不同的**规范金额，外加几个基准没有的
            // 行外金额。合并器面对这些应当一动不动——不同值算冲突、规范基准不被覆盖。
            let contradicting = base.compactMap { line -> OCRLine? in
                guard line.x > 0.5 else { return nil }
                return OCRLine(text: "8.88", x: line.x, y: line.y, width: line.width, height: line.height)
            }
            let shifted = base.compactMap { line -> OCRLine? in
                guard line.x > 0.5 else { return nil }
                return OCRLine(text: "7.77", x: line.x, y: line.y + 0.0004, width: line.width, height: line.height)
            }
            let merged = MultiScaleAmountMerger.repairingAmountTokens(
                base: base,
                alternates: [contradicting, shifted]
            )
            XCTAssertEqual(merged, base, "判据说跳过，合并却改了东西——不变量破了")
        }
    }

    func testTriggeredReceiptsAreActuallyRepairedByTheMerger() {
        // 反向确认样本有效：判据说补跑的那种票，合并器确实修得动。
        let base = Self.receipt(prices: ["3.99", "2.99", "59", "3.59", "1.29"])
        XCTAssertTrue(OCRRepairScaleTrigger.verdict(forBaseLines: base).shouldRunRepairScales)

        let alternate = Self.receipt(prices: ["3.99", "2.99", "3.59", "3.59", "1.29"])
            .filter { $0.x > 0.5 }
        let merged = MultiScaleAmountMerger.repairingAmountTokens(
            base: base,
            alternates: [alternate, alternate]
        )
        XCTAssertNotEqual(merged, base)
        XCTAssertFalse(merged.contains { $0.x > 0.5 && $0.text == "59" })
    }
}

/// 尺度编排的等价性测试：把 `MLKitReceiptOCRService.resolveLines` 的识别环节换成
/// 固定桩，于是不需要真实票图也能验两条结构性不变量——
///
/// 1. 判据说"跳过"时，**副尺度一次都不许调用**，且输出与只跑主尺度逐字节相同；
/// 2. 判据说"补跑"时，副尺度全部调用，且输出与改动前的三尺度全跑逐字节相同。
///
/// 这比"在某张票上 9 个金额都读对了"强：它管的是编排本身，与具体哪张票无关。
/// 真实票图上的端到端验证另有 `LazyRepairScaleBenchTests`（未设 BENCH_IMAGE 时 skip）。
final class LazyRepairScaleOrchestrationTests: XCTestCase {
    /// 记录每个尺度被要过几次识别结果。
    private final class RecognizerSpy {
        private(set) var requestedRoles: [OCRRecognitionScaleRole] = []
        private let linesByRole: [OCRRecognitionScaleRole: [OCRLine]]

        init(linesByRole: [OCRRecognitionScaleRole: [OCRLine]]) {
            self.linesByRole = linesByRole
        }

        func recognize(_ decision: OCRRecognitionScaleDecision) -> [OCRLine] {
            requestedRoles.append(decision.role)
            return linesByRole[decision.role] ?? []
        }
    }

    /// 1500x2000 是实验记录里那张票的尺寸，能排出主 3000 + 副 2500/3500 三个尺度。
    private static func threeScalePlan() throws -> OCRRecognitionScalePlan {
        let plan = try OCRRecognitionScalePlanner.plan(sourceWidth: 1500, sourceHeight: 2000)
        XCTAssertEqual(plan.uniqueTargets.count, 3, "这个尺寸本该排出三个不同尺度")
        return plan
    }

    private static func priceColumn(_ prices: [String]) -> [OCRLine] {
        prices.enumerated().map { index, text in
            OCRLine(text: text, x: 0.72, y: 0.85 - 0.05 * Double(index), width: 0.012 * Double(text.count), height: 0.02)
        }
    }

    private static func nameColumn(_ count: Int) -> [OCRLine] {
        (0..<count).map { index in
            OCRLine(text: "ITEM \(index)", x: 0.08, y: 0.85 - 0.05 * Double(index), width: 0.08, height: 0.02)
        }
    }

    private static func receipt(prices: [String]) -> [OCRLine] {
        nameColumn(prices.count) + priceColumn(prices)
    }

    // MARK: - 不变量 1：跳过时副尺度一次都不跑，输出等于主尺度原样

    func testCleanBaseSkipsEveryRepairScaleAndReturnsThePrimaryResultVerbatim() async throws {
        let plan = try Self.threeScalePlan()
        let base = Self.receipt(prices: ["3.99", "2.99", "6.99", "3.59", "2.99", "0.49"])
        // 副尺度这里故意给出**不同**的金额。真被调用了，输出就会变，测试立刻能看出来。
        let spy = RecognizerSpy(linesByRole: [
            .primary: base,
            .repairLow: Self.receipt(prices: ["8.88", "8.88", "8.88", "8.88", "8.88", "8.88"]),
            .repairHigh: Self.receipt(prices: ["7.77", "7.77", "7.77", "7.77", "7.77", "7.77"]),
        ])

        let resolved = await MLKitReceiptOCRService.resolveLines(
            plan: plan,
            usesLazyRepairScales: true,
            recognize: { spy.recognize($0) }
        )

        XCTAssertEqual(spy.requestedRoles, [.primary], "干净票上副尺度一次都不该跑")
        XCTAssertFalse(resolved.verdict.shouldRunRepairScales)
        XCTAssertEqual(resolved.lines, base, "跳过时输出必须是主尺度结果的原样")
    }

    // MARK: - 不变量 2：补跑时与改动前的三尺度全跑逐字节相同

    func testSuspectBaseRunsEveryRepairScaleAndMatchesTheEagerPipeline() async throws {
        let plan = try Self.threeScalePlan()
        // 复刻实验记录里的两处真实读错：3.59 只吐出 "59"，6.99 读成 "E,99"。
        let base = Self.receipt(prices: ["3.99", "2.99", "E,99", "59", "2.99", "0.49"])
        let truth = Self.receipt(prices: ["3.99", "2.99", "6.99", "3.59", "2.99", "0.49"])
        let linesByRole: [OCRRecognitionScaleRole: [OCRLine]] = [
            .primary: base,
            .repairLow: truth,
            .repairHigh: truth,
        ]

        let lazySpy = RecognizerSpy(linesByRole: linesByRole)
        let lazyResolved = await MLKitReceiptOCRService.resolveLines(
            plan: plan,
            usesLazyRepairScales: true,
            recognize: { lazySpy.recognize($0) }
        )

        let eagerSpy = RecognizerSpy(linesByRole: linesByRole)
        let eagerResolved = await MLKitReceiptOCRService.resolveLines(
            plan: plan,
            usesLazyRepairScales: false,
            recognize: { eagerSpy.recognize($0) }
        )

        XCTAssertEqual(lazySpy.requestedRoles, eagerSpy.requestedRoles, "脏票上惰性必须跑满三个尺度")
        XCTAssertEqual(lazySpy.requestedRoles, [.primary, .repairLow, .repairHigh])
        XCTAssertEqual(lazyResolved.lines, eagerResolved.lines, "补跑时输出必须与三尺度全跑逐字节相同")
        // 顺带确认这个样本确实被修好了，否则上面那条等式可能只是"两边都没修"。
        XCTAssertNotEqual(lazyResolved.lines, base)
        let repaired = lazyResolved.lines.filter { $0.x > 0.5 }.map(\.text)
        XCTAssertEqual(repaired, ["3.99", "2.99", "6.99", "3.59", "2.99", "0.49"])
    }

    // MARK: - 覆盖式对照：一批票上，惰性输出全等于激进输出

    func testLazyAndEagerAgreeOnEveryLineForAWholeBatchOfReceipts() async throws {
        let plan = try Self.threeScalePlan()
        let truth = ["3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49"]
        // 干净票 + 各种畸形票混在一起过一遍：判据要么放行、要么补跑，两条路的输出
        // 都必须与"每张票都跑三个尺度"的老行为逐字节相同。
        let bases: [[String]] = [
            truth,
            ["3.99", "2.99", "E,99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49"],
            ["3.99", "2.99", "6.99", "59", "2.99", "3.59", "0.38", "1.29", "0.49"],
            ["3.99", "2.99", "6.99", ".59", "2.99", "3.59", "0.38", "1.29", "0.49"],
            ["3.99", "2.99", "6,99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49"],
            ["$3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "0,49"],
            ["3.99", "2.99", "6.99", "3.59", "2.99", "3.59", "0.38", "1.29", "8,8"],
            ["59", "E,99", "3.59", "2.99", "3.59", "0.38", "1.29", "0.49", "3.99"],
        ]

        for baseTokens in bases {
            let base = Self.receipt(prices: baseTokens)
            let linesByRole: [OCRRecognitionScaleRole: [OCRLine]] = [
                .primary: base,
                .repairLow: Self.receipt(prices: truth),
                .repairHigh: Self.receipt(prices: truth),
            ]
            let lazySpy = RecognizerSpy(linesByRole: linesByRole)
            let eagerSpy = RecognizerSpy(linesByRole: linesByRole)
            let lazyLines = await MLKitReceiptOCRService.resolveLines(
                plan: plan, usesLazyRepairScales: true, recognize: { lazySpy.recognize($0) }
            ).lines
            let eagerLines = await MLKitReceiptOCRService.resolveLines(
                plan: plan, usesLazyRepairScales: false, recognize: { eagerSpy.recognize($0) }
            ).lines

            XCTAssertEqual(lazyLines, eagerLines, "惰性与激进结果不一致：\(baseTokens)")
        }
    }

    // MARK: - 已知且刻意的分歧：整格漏读

    /// 唯一一处惰性与激进**会**给出不同结果的情形，明写在这里，别让它悄悄发生。
    ///
    /// 基准把某一格价格整格漏读（不是读残，是一个字符都没吐）时：激进会走合并器的
    /// insert 分支把副尺度一致的金额补进来，惰性则因为判据不管这种情形而跳过。
    ///
    /// 为什么接受：实测 5 个真实输入上 insert 分支一次都没触发过；淡墨票记录在案的
    /// 失效模式是字符级残缺（总会留半截 token，归 repair 管）；而唯一能守住 insert 的
    /// 几何判据在真实小票上恒真（数量行/折扣行/按磅副行本来就没有价格列 token），
    /// 留着它惰性就完全失效。真漏了一整格时，下游 `SuspectAmountDetector.missingAmount`
    /// 会在校对页标红，用户看得见。完整依据见 `OCRRepairScaleTrigger` 的文档注释。
    func testWhollyMissingPriceCellIsTheOneAcceptedDivergence() async throws {
        let plan = try Self.threeScalePlan()
        let truth = ["3.99", "2.99", "6.99", "3.59", "2.99", "1.29"]
        var base = Self.receipt(prices: truth)
        // 把中间一行的价格 token 整个删掉——基准在那一格什么都没吐。
        let dropped = base.firstIndex { $0.x > 0.5 && $0.text == "3.59" }
        base.remove(at: try XCTUnwrap(dropped))

        let linesByRole: [OCRRecognitionScaleRole: [OCRLine]] = [
            .primary: base,
            .repairLow: Self.receipt(prices: truth),
            .repairHigh: Self.receipt(prices: truth),
        ]
        let lazySpy = RecognizerSpy(linesByRole: linesByRole)
        let eagerSpy = RecognizerSpy(linesByRole: linesByRole)
        let lazyLines = await MLKitReceiptOCRService.resolveLines(
            plan: plan, usesLazyRepairScales: true, recognize: { lazySpy.recognize($0) }
        ).lines
        let eagerLines = await MLKitReceiptOCRService.resolveLines(
            plan: plan, usesLazyRepairScales: false, recognize: { eagerSpy.recognize($0) }
        ).lines

        XCTAssertEqual(lazySpy.requestedRoles, [.primary], "整格漏读时惰性按设计跳过副尺度")
        XCTAssertEqual(lazyLines, base, "跳过时输出是主尺度原样")
        XCTAssertEqual(eagerLines.count, base.count + 1, "激进会把漏掉的金额补回来")
        XCTAssertNotEqual(lazyLines, eagerLines, "这处分歧是已知且刻意的；变了就该重新论证")
    }

    // MARK: - 主尺度抛错时的行为不变

    func testPrimaryScaleFailurePropagatesJustLikeBefore() async {
        struct Boom: Error {}
        let plan = try? OCRRecognitionScalePlanner.plan(sourceWidth: 1500, sourceHeight: 2000)
        guard let plan else { return XCTFail("排不出尺度计划") }

        do {
            _ = try await MLKitReceiptOCRService.resolveLines(
                plan: plan,
                usesLazyRepairScales: true,
                recognize: { _ in throw Boom() }
            )
            XCTFail("主尺度失败应当继续往上抛")
        } catch is Boom {
            // 预期
        } catch {
            XCTFail("抛出了预期之外的错误：\(error)")
        }
    }

    func testRepairScaleFailureIsToleratedAndFallsBackToTheBaseResult() async throws {
        struct Boom: Error {}
        let plan = try Self.threeScalePlan()
        let base = Self.receipt(prices: ["3.99", "2.99", "59", "3.59", "2.99", "0.49"])

        let resolved = try await MLKitReceiptOCRService.resolveLines(
            plan: plan,
            usesLazyRepairScales: true,
            recognize: { decision in
                guard decision.role == .primary else { throw Boom() }
                return base
            }
        )
        // 副尺度全挂 = 没有 alternates，合并器按约定原样返回基准，不该把票弄坏。
        XCTAssertEqual(resolved.lines, base)
    }
}
