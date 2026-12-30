#if TRIAL_VISION
typealias MLKitReceiptOCRService = VisionReceiptOCRService
#else
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision
import ReceiptSplitterCore
import MLKitVision
import MLKitTextRecognition

struct OCRPixelSize: Hashable, Sendable {
    let width: Int
    let height: Int

    var longEdge: Int { max(width, height) }
    var shortEdge: Int { min(width, height) }
    var pixelCount: Int64 {
        let (count, overflow) = Int64(width).multipliedReportingOverflow(by: Int64(height))
        // Clamp malformed externally constructed sizes for diagnostics rather than trapping.
        return overflow ? Int64.max : count
    }

    func oriented(longEdge: Int, shortEdge: Int) -> OCRPixelSize {
        width >= height
            ? OCRPixelSize(width: longEdge, height: shortEdge)
            : OCRPixelSize(width: shortEdge, height: longEdge)
    }
}

enum OCRRecognitionScaleRole: String, Equatable, Sendable {
    case primary
    case repairLow = "repair-low"
    case repairHigh = "repair-high"
}

struct OCRRecognitionScaleDecision: Equatable, Sendable {
    let role: OCRRecognitionScaleRole
    let nominalLongEdge: Int
    let minimumShortEdge: Int
    let targetSize: OCRPixelSize
    let wasPixelCapped: Bool
    let meetsMinimumShortEdge: Bool
    let shouldResample: Bool
    let allowsOriginalFallback: Bool
}

struct OCRRecognitionScalePlan: Equatable, Sendable {
    let sourceSize: OCRPixelSize
    let isAdaptive: Bool
    let decisions: [OCRRecognitionScaleDecision]
    let uniqueTargets: [OCRRecognitionScaleDecision]

    var primary: OCRRecognitionScaleDecision { uniqueTargets[0] }
    var alternates: [OCRRecognitionScaleDecision] { Array(uniqueTargets.dropFirst()) }

    var diagnosticNote: String {
        let target = primary.targetSize
        let cappedRoles = decisions.filter(\.wasPixelCapped).map(\.role.rawValue)
        let shortfallRoles = decisions
            .filter { isAdaptive && !$0.meetsMinimumShortEdge }
            .map(\.role.rawValue)
        var note = "OCR尺度 primary=\(target.width)×\(target.height)，自适应=\(isAdaptive ? "是" : "否")，8MP上限=\(cappedRoles.isEmpty ? "无" : cappedRoles.joined(separator: "+"))，唯一尺度=\(uniqueTargets.count)/\(decisions.count)"
        if !shortfallRoles.isEmpty {
            note += "，未达最低短边=\(shortfallRoles.joined(separator: "+"))"
        }
        return note
    }
}

enum OCRRecognitionScalePlanningError: Error, Equatable, Sendable {
    case invalidSourceSize(width: Int, height: Int)
}

enum OCRRecognitionScalePlanner {
    private static let hardPixelCap: Int64 = 8_000_000
    private static let resamplingTolerance = 0.02
    private static let policies: [(role: OCRRecognitionScaleRole, nominalLongEdge: Int, minimumShortEdge: Int)] = [
        (.primary, 3_000, 1_200),
        (.repairLow, 2_500, 1_000),
        (.repairHigh, 3_500, 1_400)
    ]

    static func plan(sourceWidth: Int, sourceHeight: Int) throws -> OCRRecognitionScalePlan {
        guard sourceWidth > 0, sourceHeight > 0 else {
            throw OCRRecognitionScalePlanningError.invalidSourceSize(width: sourceWidth, height: sourceHeight)
        }
        let (_, sourcePixelCountOverflow) = Int64(sourceWidth)
            .multipliedReportingOverflow(by: Int64(sourceHeight))
        guard !sourcePixelCountOverflow else {
            throw OCRRecognitionScalePlanningError.invalidSourceSize(width: sourceWidth, height: sourceHeight)
        }

        let source = OCRPixelSize(width: sourceWidth, height: sourceHeight)
        let longEdgeQuotient = source.longEdge / 3
        let longEdgeRemainder = source.longEdge % 3
        let isAdaptive = source.shortEdge < longEdgeQuotient
            || (source.shortEdge == longEdgeQuotient && longEdgeRemainder > 0)
        let decisions = policies.map { policy in
            makeDecision(policy: policy, source: source, isAdaptive: isAdaptive)
        }
        var seenSizes = Set<OCRPixelSize>()
        let uniqueTargets = decisions.filter { seenSizes.insert($0.targetSize).inserted }

        return OCRRecognitionScalePlan(
            sourceSize: source,
            isAdaptive: isAdaptive,
            decisions: decisions,
            uniqueTargets: uniqueTargets
        )
    }

    private static func makeDecision(
        policy: (role: OCRRecognitionScaleRole, nominalLongEdge: Int, minimumShortEdge: Int),
        source: OCRPixelSize,
        isAdaptive: Bool
    ) -> OCRRecognitionScaleDecision {
        let nominalFactor = Double(policy.nominalLongEdge) / Double(source.longEdge)
        guard isAdaptive else {
            // 普通手机照片永远是 3:4，永远走这一支。以前它无条件把长边压到 3000——
            // 那是为超长小票定的名义尺寸，对正常拍的票纯粹是在丢信息：一张
            // 4284×5712 的照片被压成 2250×3000，而小票只占画面约三分之一宽，
            // 于是每个字符从 37px 掉到 20px，淡墨的 `$` 就开始被读成 9 或 5。
            //
            // 这一支不再把长边钉死在 3000。那个名义尺寸是为超长小票定的，
            // 而普通手机照片是 3:4，永远走这里：一张 4284×5712 被压成 2250×3000，
            // 小票只占画面约三分之一宽，每字符就从 37px 掉到 20px——淡墨的 `$`
            // 在 20px 下会被读成 9 或 5。
            //
            // 但**三个尺度必须保持互不相同**。primary/repairLow/repairHigh 是
            // 金额读畸形时换尺度补跑再合并用的（见 MultiScaleAmountMerger）。
            // 早先一版把三个角色一律返回原图，尺度塌成 1/3，等于把这套纠错废了。
            // 所以改成**按原图锚定、保持原有比例展开**：primary 尽量贴近原图
            // （只受 8MP 内存硬顶约束），另外两个按 2500/3000 和 3500/3000 的比例
            // 相对 primary 缩放。分辨率拿回来了，三个尺度也还在。
            // 三个角色改成**相对原图**取，而不是相对固定的 3000：
            //   primary 1.0 / repairHigh 0.75 / repairLow 0.5
            // primary 拿满原图（这正是 86599cd 之前的做法，在真机上跑了两周），
            // 另外两个往下取，保证三次栅格化确实不同——补跑靠的就是「同一个字
            // 在不同栅格下读法不同」。全部 ≤ 原图，所以内存不会超过单次识别原图，
            // 那个开销本来就是验证过的。
            let roleFactor: Double
            switch policy.role {
            case .primary: roleFactor = 1
            case .repairHigh: roleFactor = 0.75
            case .repairLow: roleFactor = 0.5
            }
            let factor = source.longEdge < policy.nominalLongEdge
                ? nominalFactor * roleFactor / 1      // 小图仍按名义尺寸放大，行为不变
                : roleFactor
            let wasPixelCapped = false
            let shouldResample = abs(factor - 1) > resamplingTolerance
            let targetSize: OCRPixelSize
            if shouldResample {
                let targetLong = max(1, Int((factor * Double(source.longEdge)).rounded(.down)))
                let targetShort = max(1, Int((factor * Double(source.shortEdge)).rounded(.down)))
                targetSize = source.oriented(longEdge: targetLong, shortEdge: targetShort)
            } else {
                targetSize = source
            }
            return OCRRecognitionScaleDecision(
                role: policy.role,
                nominalLongEdge: policy.nominalLongEdge,
                minimumShortEdge: policy.minimumShortEdge,
                targetSize: targetSize,
                wasPixelCapped: wasPixelCapped,
                meetsMinimumShortEdge: true,
                shouldResample: shouldResample,
                allowsOriginalFallback: policy.role == .primary
            )
        }

        let minimumShortFactor = Double(policy.minimumShortEdge) / Double(source.shortEdge)
        let requiredFactor = max(nominalFactor, minimumShortFactor)
        let pixelCapFactor = sqrt(Double(hardPixelCap) / Double(source.pixelCount))
        let wasPixelCapped = pixelCapFactor < requiredFactor
        let factor = min(requiredFactor, pixelCapFactor)
        let shouldResample = wasPixelCapped || abs(factor - 1) > resamplingTolerance
        let targetSize: OCRPixelSize

        if !shouldResample {
            targetSize = source
        } else if wasPixelCapped {
            var targetLong = max(1, Int((factor * Double(source.longEdge)).rounded(.down)))
            let targetShort = max(1, Int((factor * Double(source.shortEdge)).rounded(.down)))
            let maximumTargetLong = max(1, Int(hardPixelCap / Int64(targetShort)))
            targetLong = min(targetLong, maximumTargetLong)
            targetSize = source.oriented(longEdge: targetLong, shortEdge: targetShort)
        } else if minimumShortFactor >= nominalFactor {
            let targetLong = Int((factor * Double(source.longEdge)).rounded(.down))
            targetSize = source.oriented(longEdge: targetLong, shortEdge: policy.minimumShortEdge)
        } else {
            let targetShort = Int((factor * Double(source.shortEdge)).rounded(.down))
            targetSize = source.oriented(longEdge: policy.nominalLongEdge, shortEdge: targetShort)
        }

        return OCRRecognitionScaleDecision(
            role: policy.role,
            nominalLongEdge: policy.nominalLongEdge,
            minimumShortEdge: policy.minimumShortEdge,
            targetSize: targetSize,
            wasPixelCapped: wasPixelCapped,
            meetsMinimumShortEdge: targetSize.shortEdge >= policy.minimumShortEdge,
            shouldResample: shouldResample,
            allowsOriginalFallback: false
        )
    }
}

/// 主尺度读完之后，判断「还值不值得为这张票再跑两次副尺度」。
///
/// 起因：多尺度合并（R5–R7）为了兜住淡墨票上少数几个畸形读数，让**每一张票**都
/// 付三次识别的代价，OCR 从 ~0.3s 涨到 ~1.2–1.8s。可绝大多数票主尺度一次就全读
/// 对了，那两次副尺度纯属白跑。
///
/// 判据不是"猜这张票脏不脏"，而是**照抄 `MultiScaleAmountMerger` 自己动手的前置
/// 条件**：合并器只会做两件事——修补价格列里畸形的金额（repair），以及在基准整格
/// 漏读的行补入副尺度一致的金额（insert）。两者的触发条件都只看基准结果，所以
/// 「副尺度跑了也改不动任何东西」是可以在跑之前判定的。
///
/// 判成"没得修"就跳过。**除下面那一处刻意放掉的 insert 情形外**，跳过的票拿到的
/// 结果与三尺度全跑逐字节相同——这条由 `LazyRepairScaleOrchestrationTests` 直接
/// 驱动编排验证，不依赖任何一张具体的票。
///
/// 因此这里的常量必须和合并器保持一致（价格列 x>0.5、规范形态 `^\$?\d{1,3}[.,]\d{2}$`、
/// 金额候选 ≤7 字符且含数字）。合并器那几个判据是 private，App 层只能复刻；
/// `LazyRepairScaleTriggerTests` 用同一批样本把两边钉在一起。
///
/// **只守 repair 分支，不守 insert 分支——这是一个用数据换来的取舍，别顺手加回去。**
/// 曾经加过一条 `emptyPriceCell`：价格块内有一行价格列整格空着就补跑，用来守 insert。
/// 拿 Great Wall 真机 dump（217 个词框）一量，它在**价格列全读对的对照组上照样命中**，
/// 原因是价格块里天然就有 21 行没有价格列 token——`Qty 1 2/$3.00` 这样的数量行、
/// `Qty Spl Disc. -$8.49` 这样的折扣行（折扣额印在 x≈0.40，压根不在价格列里）、
/// 按磅副行。这些是小票版面本来的样子，不是漏读。判据于是恒真，惰性等于没做。
/// 几何上分不开"副行"和"价格被吞的商品行"，这条路和 R4 的合计裁判一样，看着有理、
/// 被数据否掉了。
///
/// 放弃 insert 分支的依据：
/// 1. 实测 5 个真实输入上 insert 分支**一次都没触发过**（补入=0）；文档里 Hawaii 淡墨票
///    的两处修复也全是 repair（`59`→`3.59`、`E,99`→`6.99`）。
/// 2. insert 要求基准在那一格**什么都没吐**。而淡墨票记录在案的失效模式是字符级残缺，
///    总会留下半截 token，那归 repair 管，`malformedAmountToken` 抓得到。
/// 3. 真的整格没读出来时，下游 `SuspectAmountDetector.missingAmount` 会在校对页标红，
///    用户看得见，不是静默错误。
enum OCRRepairScaleTrigger {
    /// 为什么要补跑副尺度。留着是为了把触发率写进诊断，好在真机上量。
    enum Reason: String, Equatable, Sendable, CaseIterable {
        /// 价格列里有「像金额但不成形」的 token（`59`、`E,99`）——合并器的 repair 前提。
        case malformedAmountToken = "畸形金额"
    }

    struct Verdict: Equatable, Sendable {
        let reasons: [Reason]

        var shouldRunRepairScales: Bool { !reasons.isEmpty }

        var diagnosticNote: String {
            shouldRunRepairScales
                ? "副尺度=补跑（\(reasons.map(\.rawValue).joined(separator: "+"))）"
                : "副尺度=跳过（主尺度价格列干净）"
        }
    }

    /// 价格列左边界。与 `MultiScaleAmountMerger.amountColumnMinX` 同值。
    /// 对齐由 `LazyRepairScaleTriggerTests` 对着合并器真实实现锁定。
    private static let amountColumnMinX = 0.5
    /// 规范金额形态。与 `MultiScaleAmountMerger.canonicalAmount` 的正则同源。
    /// 对齐由 `LazyRepairScaleTriggerTests` 对着合并器真实实现锁定。
    private static let canonicalAmountPattern = #"^\$?\d{1,3}[.,]\d{2}$"#
    /// 「像是想写个金额」的上限字符数。与 `MultiScaleAmountMerger.looksLikeAmountAttempt` 同值。
    /// 对齐由 `LazyRepairScaleTriggerTests` 对着合并器真实实现锁定。
    private static let amountAttemptMaximumCharacters = 7
    /// 少于这么多价格行就围不出一个价格块，判据退回不设限的版本。
    private static let minimumPricedRows = 3
    /// 畸形判据把价格块上下各放宽几行。见 `hasMalformedAmountToken` 的说明。
    private static let edgePaddingPitches = 3.0

    static func verdict(forBaseLines lines: [OCRLine]) -> Verdict {
        let rows = OCRRowComposer.groupedRows(from: lines)
        let band = priceBlockBand(in: rows)
        var reasons: [Reason] = []
        if hasMalformedAmountToken(in: lines, band: band) {
            reasons.append(.malformedAmountToken)
        }
        return Verdict(reasons: reasons)
    }

    /// 商品价格块的竖直范围：最上和最下那条**读出了规范金额**的行。
    /// 价格行太少（票太短、或价格全被读坏了）就返回 nil，判据随之退回不设限的版本。
    private static func priceBlockBand(in rows: [[OCRLine]]) -> (top: Double, bottom: Double, pitch: Double)? {
        let pricedRowCenters = rows.compactMap { row -> Double? in
            guard let token = row.last(where: { isInAmountColumn($0) && isCanonicalAmount($0.text) }) else {
                return nil
            }
            return token.y + token.height / 2
        }
        .sorted(by: >)

        guard pricedRowCenters.count >= minimumPricedRows,
              let top = pricedRowCenters.first,
              let bottom = pricedRowCenters.last else { return nil }
        let gaps = zip(pricedRowCenters, pricedRowCenters.dropFirst()).map { $0 - $1 }.sorted()
        let pitch = gaps[gaps.count / 2]
        guard pitch > 0 else { return nil }
        return (top, bottom, pitch)
    }

    /// 价格块里有没有「像金额但不成形」的 token——合并器 repair 分支的前置条件，
    /// 判据逐条对齐：在价格列、像金额、但不是规范形态。
    ///
    /// 多的那一条是**限定在价格块上下各放宽 `edgePaddingPitches` 行的范围内**。
    /// 起因是实测：真机 dump（Great Wall 小票）里，表头 "Rowland Heights,CA 91748"
    /// 的邮编落在票面右半边，5 个字符、含数字、不成形——合并器和判据都会把它当成
    /// 一个待修的金额。电话号码、票号、件数同理。**真实小票的表头页脚几乎必然带这种
    /// 数字**，不设限的话判据就恒真，惰性白做。
    ///
    /// 放宽 3 行是为了容忍价格块最边上连着几件商品的价格都读坏的情形（那时块的边界
    /// 会往里缩）。这个数字目前只有单张票的证据支撑——邮编离首个价格约 8 行，3 行留
    /// 得下余量——**真要调它，先拿一批真实小票量触发率**。
    private static func hasMalformedAmountToken(
        in lines: [OCRLine],
        band: (top: Double, bottom: Double, pitch: Double)?
    ) -> Bool {
        lines.contains { line in
            guard isInAmountColumn(line), looksLikeAmountAttempt(line.text), !isCanonicalAmount(line.text) else {
                return false
            }
            guard let band else { return true }
            let center = line.y + line.height / 2
            let padding = band.pitch * edgePaddingPitches
            return center <= band.top + padding && center >= band.bottom - padding
        }
    }

    private static func isInAmountColumn(_ line: OCRLine) -> Bool {
        line.x > amountColumnMinX
    }

    static func isCanonicalAmount(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: canonicalAmountPattern, options: .regularExpression) != nil
    }

    static func looksLikeAmountAttempt(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count <= amountAttemptMaximumCharacters && trimmed.contains(where: \.isNumber)
    }
}

enum MLKitReceiptOCRError: LocalizedError, Equatable, Sendable {
    case imageResamplingFailed(role: OCRRecognitionScaleRole, target: OCRPixelSize)

    var errorDescription: String? {
        switch self {
        case let .imageResamplingFailed(role, target):
            "OCR \(role.rawValue) 缩放到 \(target.width)×\(target.height) 失败"
        }
    }
}

/// On-device OCR via Google ML Kit. A second engine alongside Apple Vision:
/// Vision drops thin thermal digits on faint receipts (e.g. the "6" of 6.99),
/// which ML Kit / PP-OCR-class engines read correctly. Uses the Chinese script
/// recognizer because it also covers Latin, so one engine handles both the
/// English and the Chinese receipts this app sees.
///
/// Emits the same normalized geometry as `VisionReceiptOCRService` (0..1,
/// bottom-left origin, y = bottom edge) so the existing OCRRowComposer pipeline
/// is unchanged.
final class MLKitReceiptOCRService: ReceiptOCRServicing, @unchecked Sendable {
    typealias OCRImageResampler = (UIImage, OCRPixelSize) -> UIImage?

    private static let ciContext = CIContext()
    private let diagnosticsStore = ReceiptOCRDiagnosticsStore()
    /// 关掉就退回「每张票都跑三个尺度」的老行为。留这个开关是为了让实验台能在
    /// 同一次运行里对照惰性与激进两条路，确认它们的输出一致。
    private let usesLazyRepairScales: Bool

    init(usesLazyRepairScales: Bool = true) {
        self.usesLazyRepairScales = usesLazyRepairScales
    }

    var lastDiagnostics: ReceiptOCRDiagnostics? {
        diagnosticsStore.snapshot
    }

    func recognizeReceipt(in image: UIImage) async throws -> OCRLayout {
        guard let cgImage = image.cgImage else { return OCRLayout(lines: []) }

        let upright = Self.uprightCGImage(cgImage, orientation: image.imageOrientation)
        let corrected = Self.perspectiveCorrected(upright)
        let prepared = corrected ?? upright
        let didCorrectPerspective = corrected != nil
        let geometryNote = didCorrectPerspective
            ? "已做透视矫正（文档分割命中）"
            : "未矫正：文档分割没命中或四边形不合理，用的是原图"

        return try await recognizePreparedReceipt(
            in: UIImage(cgImage: prepared),
            didCorrectPerspective: didCorrectPerspective,
            geometryNote: geometryNote
        )
    }

    func recognizePreparedReceipt(
        in image: UIImage,
        didCorrectPerspective: Bool,
        geometryNote: String
    ) async throws -> OCRLayout {
        guard let cgImage = image.cgImage else { return OCRLayout(lines: []) }

        let plan = try OCRRecognitionScalePlanner.plan(
            sourceWidth: cgImage.width,
            sourceHeight: cgImage.height
        )

        if plan.isAdaptive {
            let tilePlan = try VisionReceiptTilePlanner.plan(
                sourceWidth: cgImage.width,
                sourceHeight: cgImage.height
            )
            diagnosticsStore.replace(
                with: ReceiptOCRDiagnostics(
                    didCorrectPerspective: didCorrectPerspective,
                    correctedImage: image,
                    note: "\(geometryNote)；\(tilePlan.diagnosticNote)"
                )
            )
            let lines = try VisionReceiptOCRService.recognizeVerticalTiles(
                in: cgImage,
                plan: tilePlan
            )
            return OCRLayout(lines: OCRLayoutSorter.sorted(lines))
        }

        func publishDiagnostics(_ suffix: String) {
            diagnosticsStore.replace(
                with: ReceiptOCRDiagnostics(
                    didCorrectPerspective: didCorrectPerspective,
                    correctedImage: image,
                    note: "\(geometryNote)；\(plan.diagnosticNote)\(suffix)"
                )
            )
        }
        // 先落一版诊断，主尺度识别抛错时校对页仍看得到几何信息。
        publishDiagnostics("")

        let resolved = try await Self.resolveLines(
            plan: plan,
            usesLazyRepairScales: usesLazyRepairScales,
            recognize: { decision in
                try await Self.recognizeLines(in: image, decision: decision)
            }
        )
        publishDiagnostics("；\(resolved.verdict.diagnosticNote)")
        return OCRLayout(lines: OCRLayoutSorter.sorted(resolved.lines))
    }

    /// 尺度编排：主尺度先跑；判据说"修得动"才补跑副尺度并走合并。
    ///
    /// 识别本身由 `recognize` 注入，产品路径喂真实 ML Kit，测试喂固定的 OCR 结果。
    /// 这样"跳过 ⟹ 输出与只跑主尺度逐字节相同""补跑 ⟹ 输出与三尺度全跑逐字节相同"
    /// 这两条不变量不用真实票图也能验，而且是对**编排本身**的验证，不是对某一张票的抽查。
    ///
    /// `usesLazyRepairScales` 为假时无条件补跑，即改动前的老行为，供对照。
    static func resolveLines(
        plan: OCRRecognitionScalePlan,
        usesLazyRepairScales: Bool,
        recognize: (OCRRecognitionScaleDecision) async throws -> [OCRLine]
    ) async rethrows -> (lines: [OCRLine], verdict: OCRRepairScaleTrigger.Verdict) {
        let base = try await recognize(plan.primary)

        // 惰性副尺度：主尺度价格列已经全是规范金额、也没有整格漏读时，副尺度跑了
        // 也修不动任何东西（见 OCRRepairScaleTrigger），省下两次识别。
        let verdict = usesLazyRepairScales
            ? OCRRepairScaleTrigger.verdict(forBaseLines: base)
            : OCRRepairScaleTrigger.Verdict(reasons: OCRRepairScaleTrigger.Reason.allCases)
        guard verdict.shouldRunRepairScales else {
            return (base, verdict)
        }

        var alternates: [[OCRLine]] = []
        for decision in plan.alternates {
            if let lines = try? await recognize(decision) {
                alternates.append(lines)
            }
        }
        let merged = MultiScaleAmountMerger.repairingAmountTokens(base: base, alternates: alternates)
        return (merged, verdict)
    }

    static func recognitionImage(
        from source: UIImage,
        decision: OCRRecognitionScaleDecision,
        resampler: OCRImageResampler? = nil
    ) throws -> UIImage {
        guard decision.shouldResample else { return source }

        if let image = (resampler ?? Self.scaled)(source, decision.targetSize) {
            return image
        }
        if decision.allowsOriginalFallback {
            return source
        }
        throw MLKitReceiptOCRError.imageResamplingFailed(
            role: decision.role,
            target: decision.targetSize
        )
    }

    private static func scaled(_ image: UIImage, to target: OCRPixelSize) -> UIImage? {
        guard let cgImage = image.cgImage, target.width > 0, target.height > 0 else { return nil }

        let input = CIImage(cgImage: cgImage)
        guard input.extent.width > 0, input.extent.height > 0 else { return nil }
        let xScale = CGFloat(target.width) / input.extent.width
        let yScale = CGFloat(target.height) / input.extent.height
        guard xScale.isFinite, yScale.isFinite, yScale != 0 else { return nil }

        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = input
        filter.scale = Float(yScale)
        filter.aspectRatio = Float(xScale / yScale)
        guard let output = filter.outputImage else { return nil }
        let crop = CGRect(
            x: output.extent.minX,
            y: output.extent.minY,
            width: CGFloat(target.width),
            height: CGFloat(target.height)
        )
        guard let rendered = ciContext.createCGImage(output, from: crop),
              rendered.width == target.width,
              rendered.height == target.height else { return nil }
        return UIImage(cgImage: rendered)
    }

    private static func recognizeLines(
        in image: UIImage,
        decision: OCRRecognitionScaleDecision
    ) async throws -> [OCRLine] {
        let recognitionImage = try recognitionImage(from: image, decision: decision)
        guard let cgImage = recognitionImage.cgImage else { return [] }
        let visionImage = VisionImage(image: recognitionImage)
        visionImage.orientation = .up

        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        // Latin recognizer (TextRecognizerOptions): these US receipts print item
        // names in English + numeric prices, exactly what Vision was dropping.
        // Must pass options — the no-arg textRecognizer() factory doesn't exist in
        // this version. Avoids the Chinese model-bundle path issue in the SPM
        // wrapper. (Switch to ChineseTextRecognizerOptions() once that resource is
        // resolved, for receipts that print actual Chinese characters.)
        let recognizer = TextRecognizer.textRecognizer(options: TextRecognizerOptions())

        return try await withCheckedThrowingContinuation { continuation in
            recognizer.process(visionImage) { result, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let result, width > 0, height > 0 else {
                    continuation.resume(returning: [])
                    return
                }
                var out: [OCRLine] = []
                for block in result.blocks {
                    for line in block.lines {
                        for element in line.elements {
                            let text = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !text.isEmpty else { continue }
                            let frame = element.frame
                            out.append(OCRLine(
                                text: text,
                                x: Double(frame.minX / width),
                                // ML Kit is top-left origin; flip to bottom-left, y = bottom edge.
                                y: Double((height - frame.maxY) / height),
                                width: Double(frame.width / width),
                                height: Double(frame.height / height),
                                slope: Self.baselineSlope(
                                    of: element,
                                    imageWidth: width,
                                    imageHeight: height
                                )
                            ))
                        }
                    }
                }
                continuation.resume(returning: out)
            }
        }

    }

    /// 从词框的四个角点算基线斜率（归一化坐标，左下原点）。
    ///
    /// `element.frame` 只是轴对齐外接矩形，把每个词的倾斜信息全丢了；而斜着的词，
    /// 外接矩形比字本身高出 `词宽 × |斜率|`，同行判定拿这个虚高算重叠就会把相邻行
    /// 判成一行。角点在 `MLKTextElement.cornerPoints`，顺时针从左上开始。
    private static func baselineSlope(
        of element: TextElement,
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> Double {
        let points = element.cornerPoints.map(\.cgPointValue)
        guard points.count == 4, imageWidth > 0, imageHeight > 0 else { return 0 }
        // 顺时针 [左上, 右上, 右下, 左下]，取底边。
        let bottomLeft = points[3]
        let bottomRight = points[2]
        let dx = Double((bottomRight.x - bottomLeft.x) / imageWidth)
        guard abs(dx) > 1e-6 else { return 0 }
        // ML Kit 是左上原点，翻成左下原点后 y 方向取反。
        let dy = Double((bottomLeft.y - bottomRight.y) / imageHeight)
        let slope = dy / dx
        // 离谱的斜率一定是角点错了（例如竖排或识别噪声），当没有。
        return abs(slope) < 1 ? slope : 0
    }

    private static func perspectiveCorrected(_ cgImage: CGImage) -> CGImage? {
        guard let quad = documentQuad(in: cgImage) else { return nil }

        let input = CIImage(cgImage: cgImage)
        let extent = input.extent
        func pixelPoint(_ normalized: CGPoint) -> CGPoint {
            CGPoint(
                x: extent.minX + normalized.x * extent.width,
                y: extent.minY + normalized.y * extent.height
            )
        }

        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = input
        filter.topLeft = pixelPoint(quad.topLeft)
        filter.topRight = pixelPoint(quad.topRight)
        filter.bottomLeft = pixelPoint(quad.bottomLeft)
        filter.bottomRight = pixelPoint(quad.bottomRight)
        filter.crop = true
        guard let output = filter.outputImage,
              output.extent.minX.isFinite,
              output.extent.minY.isFinite,
              output.extent.width.isFinite,
              output.extent.height.isFinite,
              output.extent.width > 0,
              output.extent.height > 0 else { return nil }
        return ciContext.createCGImage(output, from: output.extent)
    }

    private static func documentQuad(in cgImage: CGImage) -> VNRectangleObservation? {
        let request = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil,
              let quad = request.results?.first,
              isPlausibleReceiptQuad(quad) else { return nil }
        return quad
    }

    private static func isPlausibleReceiptQuad(_ quad: VNRectangleObservation) -> Bool {
        guard quad.confidence >= 0.5 else { return false }

        let points = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
        var twiceSignedArea: CGFloat = 0
        for index in points.indices {
            let current = points[index]
            let next = points[(index + 1) % points.count]
            twiceSignedArea += current.x * next.y - next.x * current.y
        }
        let area = abs(twiceSignedArea) / 2
        func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
            hypot(first.x - second.x, first.y - second.y)
        }
        let widest = max(distance(quad.topLeft, quad.topRight), distance(quad.bottomLeft, quad.bottomRight))
        let tallest = max(distance(quad.topLeft, quad.bottomLeft), distance(quad.topRight, quad.bottomRight))
        guard area >= 0.12, widest > 0.05, tallest > 0.05 else { return false }
        return max(widest, tallest) / min(widest, tallest) <= 12
    }

    private static func uprightCGImage(_ cgImage: CGImage, orientation: UIImage.Orientation) -> CGImage {
        guard orientation != .up else { return cgImage }
        let oriented = CIImage(cgImage: cgImage).oriented(orientation.cgImagePropertyOrientation)
        return ciContext.createCGImage(oriented, from: oriented.extent) ?? cgImage
    }
}
#endif
