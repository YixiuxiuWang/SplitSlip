import SwiftUI
import ReceiptSplitterCore
import UIKit

struct ReceiptReviewView: View {
    @State var viewModel: ReceiptReviewViewModel
    let ledgerViewModel: LedgerViewModel
    let source: ReceiptSource
    let original: FishGraph?
    let importedID: UUID?
    let desktopRevision: Int?
    let desktopChecked: Bool
    /// Raw OCR layout behind this receipt, if any. When present, a debug toolbar
    /// button lets the user export it to reproduce a misparse off-device.
    let debugOCRLayout: OCRLayout?
    /// 几何矫正的诊断结果，和 OCR dump 一起导出。
    let debugOCRDiagnostics: ReceiptOCRDiagnostics?
    let onReceiptSaved: () -> Void
    @State private var selectedPayerId: UUID
    @State private var showSplit = false
    @State private var ocrDumpFile: OCRDumpFile?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 手动展开小费卡片。餐饮票和已经加过小费的票自动展开，不用点这一下。
    @State private var didExpandTip = false
    /// 未归类行用 offset 当 id 时，删中间一行会让 SwiftUI 以为是最后一行消失，
    /// 动画跑在错的行上。给每行一个稳定 UUID。
    @State private var unassignedLineIDs: [UUID]
    @ScaledMetric(relativeTo: .headline) private var itemIconSize: CGFloat = 34
    /// 金额框的宽度**上限**，不是常驻宽度——框内用隐形 Text 按当前金额撑尺寸
    /// （见 editableItemRow），金额短时把地还给商品名。96 只兜离谱长的金额。
    @ScaledMetric(relativeTo: .headline) private var itemAmountFieldWidth: CGFloat = 96
    /// 项目图标的封顶尺寸。那个 emoji 是纯装饰（`accessibilityHidden`），AX5 下
    /// 却会被放大到 110pt，把同一行的商品名挤到只剩两三个字。装饰性图形不必跟着
    /// 字号一路放大，封在 1.6 倍，省下的宽度留给名字。
    private var cappedItemIconSize: CGFloat { min(itemIconSize, 54) }
    /// emoji 字号跟着圆一起封顶：只封圆不封字，放大后的 emoji 会涨出圆外，被
    /// `clipShape(Circle())` 削掉一角。比例取自标准字号下的 title3 / 34pt，
    /// 这样标准字号的观感和以前一模一样，整个图标始终作为一体缩放。
    private var itemIconGlyphSize: CGFloat { cappedItemIconSize * 20 / 34 }
    @ScaledMetric(relativeTo: .headline) private var summaryAmountFieldWidth: CGFloat = 112
    /// 刚好让"不给/15%/18%/20%/25%"五个档位在标准字号下排成一行；字号放大后
    /// 自适应网格自己换行。
    @ScaledMetric(relativeTo: .subheadline) private var tipChipMinimumWidth: CGFloat = 54

    init(
        viewModel: ReceiptReviewViewModel,
        ledgerViewModel: LedgerViewModel,
        source: ReceiptSource,
        importedID: UUID? = nil,
        desktopRevision: Int? = nil,
        desktopChecked: Bool = false,
        original: FishGraph? = nil,
        debugOCRLayout: OCRLayout? = nil,
        debugOCRDiagnostics: ReceiptOCRDiagnostics? = nil,
        onReceiptSaved: @escaping () -> Void
    ) {
        _viewModel = State(initialValue: viewModel)
        _unassignedLineIDs = State(
            initialValue: viewModel.parsedReceipt.unassignedAmountLines.map { _ in UUID() }
        )
        self.ledgerViewModel = ledgerViewModel
        self.source = source
        self.importedID = importedID
        self.desktopRevision = desktopRevision
        self.desktopChecked = desktopChecked
        self.original = original
        self.debugOCRLayout = debugOCRLayout
        self.debugOCRDiagnostics = debugOCRDiagnostics
        self.onReceiptSaved = onReceiptSaved
        _selectedPayerId = State(initialValue: Self.initialPayerId(existingReceipt: original?.receipt, ledgerViewModel: ledgerViewModel))
    }

    private static func initialPayerId(existingReceipt: Receipt?, ledgerViewModel: LedgerViewModel) -> UUID {
        if let payerId = existingReceipt?.payerPersonId {
            return payerId
        }
        let validIds = Set(([ledgerViewModel.selfPerson] + ledgerViewModel.people).map(\.id))
        if let defaultPayerId = UserDefaultsAppSettingsStore().loadDefaultPayerId(), validIds.contains(defaultPayerId) {
            return defaultPayerId
        }
        return ledgerViewModel.selfPerson.id
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(desktopChecked ? "分账" : (original == nil ? "校对" : "编辑账单"))
                        .font(.largeTitle.weight(.bold))
                    Text(desktopChecked ? "鱼已校对 · " + viewModel.parsedReceipt.merchantName : "确认项目、金额、优惠和付款人")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.muted)
                }

                if desktopChecked {
                    Picker("付款人", selection: $selectedPayerId) {
                        ForEach(people, id: \.id) { person in Text(person.name).tag(person.id) }
                    }
                    .moduleCard()
                } else {
                    receiptCard
                    itemsSection
                    unassignedLinesSection
                    summarySection
                }
                tipSection
            }
            .padding(Space.lg)
        }
        .actionBar { continueButton }
        .glassTabBarClearance()
        .appScreenBackground()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(desktopChecked ? "小票分账" : "校对小票")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { dismissKeyboard() }
            }
            if let debugOCRLayout {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        exportOCRDump(debugOCRLayout)
                    } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                    }
                    .accessibilityLabel("导出原始 OCR")
                }
            }
        }
        .sheet(item: $ocrDumpFile) { file in
            ActivityShareSheet(activityItems: file.urls)
        }
        .navigationDestination(isPresented: $showSplit) {
            if let original {
                SplitMatrixView(
                    viewModel: SplitMatrixViewModel(
                        parsedReceipt: viewModel.parsedReceipt, payer: selectedPayer, people: people, source: source,
                        existingReceipt: original.receipt, existingItems: original.receiptItems,
                        existingShares: original.itemShares, itemRowIdentifiers: viewModel.itemRowIdentifiers
                    ),
                    ledgerViewModel: ledgerViewModel, onReceiptSaved: onReceiptSaved
                )
                .environment(\.fishOriginal, original)
            } else {
                ParticipantSelectionView(
                    ledgerViewModel: ledgerViewModel,
                    onReceiptSaved: onReceiptSaved
                ) { participants in
                    SplitMatrixViewModel(
                        parsedReceipt: viewModel.parsedReceipt,
                        payer: selectedPayer,
                        people: people,
                        source: source,
                        defaultParticipants: participants,
                        history: ledgerViewModel.splitHistory,
                        receiptId: importedID ?? UUID(),
                        desktopRevision: desktopRevision
                    )
                }
            }
        }
    }

    private var receiptCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("商家")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.muted)
                TextField("商家", text: $viewModel.parsedReceipt.merchantName, axis: .vertical)
                    .accessibilityIdentifier("review.merchant")
                    .accessibilityLabel("商家")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.title3.weight(.bold))
                    .textInputAutocapitalization(.words)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("日期")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.muted)
                TextField("YYYY-MM-DD", text: $viewModel.parsedReceipt.dateISO8601)
                    .font(.headline)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("付款人")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.muted)
                Picker("付款人", selection: $selectedPayerId) {
                    ForEach(people) { person in
                        Text(person.name).tag(person.id)
                    }
                }
                .pickerStyle(.menu)
                .tint(AppTheme.primary)
                .modifier(MenuPickerAlignment())
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("分类")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.muted)
                let selected = viewModel.parsedReceipt.category ?? .other
                Menu {
                    Picker("分类", selection: Binding(
                        get: { viewModel.parsedReceipt.category ?? .other },
                        // 只有经过这里的改动才会记入商家分类偏好。
                        set: { viewModel.selectCategory($0) }
                    )) {
                        ForEach(ReceiptCategory.allCases, id: \.self) { category in
                            Label(category.displayName, systemImage: category.symbolName).tag(category)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: Space.iconLabel) {
                        Image(systemName: selected.symbolName).imageScale(.small)
                        Text(selected.displayName)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(.body)
                    .foregroundStyle(AppTheme.primary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("分类")
                .accessibilityValue(selected.displayName)
            }

            Divider()
                .overlay(AppTheme.line)

            AdaptiveHStack(spacing: Space.sm, alignment: .center) {
                Text("结构化结果")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(AppTheme.chipTint)
                    .clipShape(Capsule())
                Spacer()
                Text(Money(minorUnits: viewModel.parsedReceipt.totalMinor, currency: viewModel.parsedReceipt.currency).displayString)
                    .font(.headline.weight(.bold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
            }

            if let message = viewModel.validationMessage {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.negative)
                    if let detail = viewModel.validationDetailMessage {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(AppTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let hint = viewModel.reconciliationHint {
                        // 红色只留给「差多少」。差在哪、该做什么用墨色，
                        // 三行都红就没有强调了。
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(AppTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .moduleCard()
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(icon: "sum", title: "汇总", tint: AppTheme.paletteColor(AppTheme.alexHex))
            ForEach(ReceiptReviewViewModel.summaryFieldsInDisplayOrder, id: \.self) { field in
                editableAmountRow(field: field)
            }
        }
        .moduleCard(light: true)
    }

    /// 餐厅小费是刷卡后手写在签购单上的，小票上印不出来。这张卡片让用户按比例或
    /// 直接填金额补一笔，它不参与票面对账，只加在实付合计上一起分摊。
    private var tipSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveHStack(spacing: Space.sm, alignment: .center) {
                CardHeader(icon: "percent", title: "小费", tint: AppTheme.paletteColor(AppTheme.warmHex))
                Spacer()
                if !isTipExpanded {
                    Button("加小费") {
                        didExpandTip = true
                    }
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(AppTheme.chipTint)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                }
            }

            if isTipExpanded {
                tipCard
            }
        }
        .moduleCard(light: true)
    }

    /// 餐饮票默认摊开——这正是要补小费的场景；其他票收起来，别占地方。
    private var isTipExpanded: Bool {
        didExpandTip || viewModel.parsedReceipt.category == .dining || viewModel.customTipMinor != 0
    }

    private var tipCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("餐厅小费通常不印在小票上。在这里补一笔，它会和税费一起按各人消费比例分摊。")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            PillSegmentedControl(
                values: [ReceiptReviewViewModel.TipEntryMode.percent, .amount],
                selection: Binding(
                    get: { viewModel.tipMode },
                    set: { mode in withTipInteraction { viewModel.setTipMode(mode) } }
                ),
                title: { $0 == .percent ? "按比例" : "按金额" }
            )

            switch viewModel.tipMode {
            case .percent:
                tipPercentControls
            case .amount:
                tipAmountControls
            }

            Divider()
                .overlay(AppTheme.line)

            AdaptiveHStack(spacing: Space.sm, alignment: .center) {
                Text("实付合计")
                    .font(.headline.weight(.bold))
                Spacer()
                Text(Money(minorUnits: viewModel.payableTotalMinor, currency: viewModel.parsedReceipt.currency).displayString)
                    .font(.headline.weight(.bold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
            }
        }
    }

    @ViewBuilder
    private var tipPercentControls: some View {
        PillSegmentedControl(
            values: TipBase.allCases,
            selection: Binding(
                get: { viewModel.tipBase },
                set: { base in withTipInteraction { viewModel.setTipBase(base) } }
            ),
            title: { $0 == .preTax ? "税前小计" : "税后总额" }
        )

        tipChipGrid {
            tipChip(title: "不给", isSelected: viewModel.isNoTipSelected) {
                viewModel.selectTipBasisPoints(nil)
            }
            ForEach(viewModel.tipPresetBasisPoints, id: \.self) { basisPoints in
                tipChip(
                    title: viewModel.tipPresetTitle(basisPoints),
                    isSelected: viewModel.isTipPercentSelected(basisPoints)
                ) {
                    viewModel.selectTipBasisPoints(basisPoints)
                }
            }
        }

        if let formula = viewModel.tipFormulaText {
            Text(formula)
                .font(.caption)
                .foregroundStyle(AppTheme.primary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }

        tipInputRow(
            title: "自定义比例",
            suffix: "%",
            canonicalText: viewModel.customTipPercentText
        ) { text in
            viewModel.updateCustomTipPercent(text: text)
        }
    }

    @ViewBuilder
    private var tipAmountControls: some View {
        tipChipGrid {
            tipChip(title: "不给", isSelected: viewModel.isNoTipSelected) {
                viewModel.selectTipAmount(nil)
            }
            ForEach(viewModel.tipPresetAmountsMinor, id: \.self) { amountMinor in
                tipChip(
                    title: viewModel.tipAmountTitle(amountMinor),
                    isSelected: viewModel.isTipAmountSelected(amountMinor)
                ) {
                    viewModel.selectTipAmount(amountMinor)
                }
            }
        }

        tipInputRow(
            title: "自定义金额",
            suffix: nil,
            canonicalText: viewModel.customTipAmountText
        ) { text in
            viewModel.updateCustomTipAmount(text: text)
        }
    }

    private func tipChipGrid<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tipChipMinimumWidth), spacing: 8)], spacing: 8) {
            content()
        }
    }

    private func tipChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withTipInteraction(action)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(isSelected ? AppTheme.primary : AppTheme.surfaceTint)
                .foregroundStyle(isSelected ? AppTheme.onAccent : AppTheme.ink)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tipInputRow(
        title: String,
        suffix: String?,
        canonicalText: String,
        onEdit: @escaping (String) -> Void
    ) -> some View {
        // 无障碍字号下换成上下两行——横排时"自定义比例"会被输入框挤成一列一个
        // 字。输入框给的是宽度上限而不是定值：AX5 下 112pt 会放大到 340pt+，
        // 定值会把内容顶出卡片、被 appCard 的圆角裁掉，而右对齐的数字恰好在被
        // 裁的那一侧。
        AdaptiveHStack(spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            TipTextField(
                canonicalText: canonicalText,
                suffix: suffix,
                maxWidth: summaryAmountFieldWidth,
                onEdit: { text in
                    didExpandTip = true
                    onEdit(text)
                }
            )
        }
    }

    /// 动过小费卡片就把它钉在展开状态：否则把小费清零或改掉分类时，
    /// 卡片会当场收起来，用户正在填的东西凭空消失。
    private func withTipInteraction(_ body: () -> Void) {
        didExpandTip = true
        // 收起键盘，让输入框把草稿换回规范值——否则点了档位，框里还留着
        // 用户上一秒敲的数字。
        dismissKeyboard()
        body()
    }

    @ViewBuilder
    private var unassignedLinesSection: some View {
        if !viewModel.parsedReceipt.unassignedAmountLines.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(icon: "questionmark.circle", title: "未归类金额行", tint: AppTheme.paletteColor(AppTheme.miaHex))
                Text("这些 OCR 行包含金额但未被识别为项目，可以转为项目或忽略")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)

                ForEach(Array(zip(unassignedLineIDs, viewModel.parsedReceipt.unassignedAmountLines)), id: \.0) { id, line in
                    unassignedLineRow(id: id, line: line)
                }
            }
            .moduleCard(light: true)
        }
    }

    private var hasUnassignedLines: Bool {
        !viewModel.parsedReceipt.unassignedAmountLines.isEmpty
    }

    /// 这一行整行就是给人读那句 OCR 原文用的，读不到就没法判断该转项目还是忽略。
    /// 并排时"转为项目"四个字加叉号按钮在无障碍字号下要吃掉 230pt 开外，原文只剩
    /// 三四个字（"SUBT / OTAL…"），所以换轴：原文一行，两个动作挪到下面一行。
    /// 行数上限同理放开——AX5 下卡死两行照样把整句截没。
    private func unassignedLineRow(id: UUID, line: String) -> some View {
        AdaptiveHStack(spacing: 12, alignment: .center) {
            Text(line)
                .font(.subheadline)
                .foregroundStyle(AppTheme.ink)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 12) {
                Button {
                    guard let index = unassignedLineIDs.firstIndex(of: id) else { return }
                    viewModel.convertUnassignedLineToItem(at: index)
                    unassignedLineIDs.remove(at: index)
                } label: {
                    Text("转为项目")
                        .font(.fieldLabel)
                        .foregroundStyle(AppTheme.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(AppTheme.chipTint, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("转为项目，\(line)")

                Button {
                    guard let index = unassignedLineIDs.firstIndex(of: id) else { return }
                    viewModel.ignoreUnassignedLine(at: index)
                    unassignedLineIDs.remove(at: index)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 30, height: 30)
                        .background(AppTheme.surfaceTint)
                        .foregroundStyle(AppTheme.muted)
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("忽略该行，\(line)")
            }
        }
        .padding(.vertical, Space.xs)
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardHeader(icon: "list.bullet", title: "项目", tint: AppTheme.primary)
                Spacer()
                Button {
                    viewModel.addItem()
                } label: {
                    AddButtonLabel()
                        .font(.headline.weight(.semibold))
                        .background(AppTheme.surface)
                        .foregroundStyle(AppTheme.primary)
                        .clipShape(Circle())
                        .overlay {
                            Circle().stroke(AppTheme.line, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加项目")
            }

            ForEach(Array(viewModel.itemRowIdentifiers.enumerated()), id: \.element) { index, _ in
                if index > 0 { RowRule(iconSize: itemIconSize) }
                editableItemRow(index: index)
            }
        }
        .moduleCard()
    }

    /// 一行四段（图标、名字、金额、删除）在无障碍字号下没有并排的余地：
    /// `itemIconSize` 和 `itemAmountFieldWidth` 被 `@ScaledMetric` 放大后，两个定值
    /// 加上删除按钮和内外 padding 就超过 iPhone 上仅有的 313pt——商品名那一列被挤成
    /// 零宽度彻底看不见，金额和删除按钮顶到屏幕外、被 appCard 的圆角裁掉，整页还跟着
    /// 横向溢出。所以分成「图标 + 名字」和「金额 + 删除」两段，交给 `AdaptiveHStack`
    /// 在无障碍字号下改成上下两行；金额框也换成宽度上限，好让它跟着可用宽度缩。
    private func editableItemRow(index: Int) -> some View {
        let suspect = viewModel.isItemAmountSuspect(at: index)
        return AdaptiveHStack(spacing: 12, alignment: .center) {
            HStack(spacing: 12) {
                Text(viewModel.itemIcon(at: index))
                    .font(.system(size: itemIconGlyphSize))
                    .frame(width: cappedItemIconSize, height: cappedItemIconSize)
                    .background(AppTheme.surfaceTint)
                    .clipShape(Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 8) {
                    TextField("项目名", text: Binding(
                        get: { viewModel.itemName(at: index) },
                        set: { viewModel.updateItemName(at: index, text: $0) }
                    ))
                    .font(.headline)

                    Text(viewModel.itemSourceLine(at: index))
                        .font(.caption)
                        .foregroundStyle(AppTheme.muted)
                        .lineLimit(1)
                    if let tag = viewModel.itemTaxCRVTag(at: index) {
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AppTheme.chipTint)
                            .clipShape(Capsule())
                    }
                    if let reason = viewModel.itemSuspectReasonText(at: index) {
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.negative)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 12) {
                if suspect {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(AppTheme.negative)
                        .accessibilityLabel(viewModel.itemSuspectReasonText(at: index) ?? "金额可能漏识，请核对")
                }
                // 输入框宽度跟着金额本身走（同字体的隐形 Text 撑尺寸）：金额短就把
                // 地还给名字，金额长再长回来。定值/定上限在窄屏上两头不讨好——SE 的
                // 行宽只有 240pt，"3.99" 只需要 40pt 却占走 96pt，名字被挤到三个字；
                // 而把上限一味调小，"123.45" 这类六七位的金额又会被截尾。下限 44pt
                // 保住点按目标，上限照旧 96pt 兜住离谱长的金额（和以前同一个天花板）。
                ZStack(alignment: .trailing) {
                    Text({ let t = viewModel.amountText(for: viewModel.itemAmountMinor(at: index)); return t.isEmpty ? "0.00" : t }())
                        .font(.headline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .opacity(0)
                        .accessibilityHidden(true)
                    TextField("0.00", text: Binding(
                        get: { viewModel.amountText(for: viewModel.itemAmountMinor(at: index)) },
                        set: { viewModel.updateItemAmount(at: index, text: $0) }
                    ))
                    .font(.headline.weight(.semibold))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .foregroundStyle(suspect ? AppTheme.negative : AppTheme.ink)
                }
                // fixedSize 让 ZStack 上报"理想宽度"（即隐形 Text 的内容宽度）而不是
                // 吃满提议宽度——没有它，只要行里还有空间，frame(maxWidth:) 就会
                // 直接取到上限，隐形 Text 形同虚设。frame 在 fixedSize 的 nil 提议下
                // 把理想宽度夹进 [44, 96]：下限保点按目标，上限兜离谱长的金额。
                .frame(minWidth: 44, maxWidth: itemAmountFieldWidth, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)

                Button {
                    viewModel.removeItem(at: index)
                } label: {
                    Image(systemName: "minus")
                        .font(.caption.weight(.bold))
                        .frame(width: 30, height: 30)
                        .background(AppTheme.surfaceTint)
                        .foregroundStyle(AppTheme.negative)
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除第 \(index + 1) 项，\(viewModel.itemName(at: index))")
            }
        }
        .padding(.vertical, Space.xs)
    }

    private func editableAmountRow(field: ReceiptReviewViewModel.SummaryField) -> some View {
        editableAmountRow(title: field.title, amountText: Binding(
            get: { viewModel.amountText(for: field) },
            set: { viewModel.updateSummaryAmount(field, text: $0) }
        ), emphasized: field.isEmphasized)
    }

    private func editableAmountRow(title: String, amountText: Binding<String>, emphasized: Bool = false) -> some View {
        // 输入框给宽度上限而不是定值：@ScaledMetric 在无障碍字号下会把 112pt 放到
        // 340pt 开外，定值会连同标签一起把整页顶宽，右对齐的金额正好落在被裁的
        // 那一侧。换行也交给 AdaptiveHStack。
        AdaptiveHStack(spacing: 12) {
            Text(title)
                .font(emphasized ? .headline.weight(.bold) : .headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextField("0.00", text: amountText)
                .font(.headline.weight(.semibold))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(maxWidth: summaryAmountFieldWidth, alignment: .trailing)
        }
        .padding(.vertical, Space.xs)
    }

    private var continueButton: some View {
        Button {
            // 到这一步商家名才算定下来（下拉框在商家输入框下面，用户常常是先改分类
            // 再回头改商家名）。用最终的名字记住这次选择，key 才不会记错店。
            viewModel.commitUserCategoryChoiceIfNeeded()
            showSplit = true
        } label: {
            Text("继续分账")
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(Rectangle())
        }
            .background(viewModel.isValid ? AppTheme.primary : AppTheme.quiet.opacity(0.35))
            .foregroundStyle(AppTheme.onAccent)
            .clipShape(Capsule())
            .disabled(!viewModel.isValid)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func exportOCRDump(_ layout: OCRLayout) {
        guard let url = try? OCRLayoutDebugDump.writeFile(
            for: layout,
            merchant: viewModel.parsedReceipt.merchantName,
            parsed: viewModel.parsedReceipt,
            diagnostics: debugOCRDiagnostics
        ) else { return }
        // 连送进识别器的那张图一起分享：分割框错了的话图会明显歪掉或缺一块，
        // 比对着坐标猜快得多。
        let imageURL = debugOCRDiagnostics.flatMap {
            OCRLayoutDebugDump.writeCorrectedImage($0, merchant: viewModel.parsedReceipt.merchantName)
        }
        ocrDumpFile = OCRDumpFile(urls: [url] + (imageURL.map { [$0] } ?? []))
    }

    private var people: [Person] {
        [ledgerViewModel.selfPerson] + ledgerViewModel.people
    }

    private var selectedPayer: Person {
        people.first { $0.id == selectedPayerId } ?? ledgerViewModel.selfPerson
    }
}

private struct OCRDumpFile: Identifiable {
    let id = UUID()
    let urls: [URL]
}

/// 小费输入框。把视图模型的规范值直接绑到 TextField 上是打不出小数的：敲到
/// "17." 时规范值回写成 "17"，小数点当场被吞，再敲 "5" 就成了 175%。所以聚焦
/// 期间用本地草稿，逐字上报给视图模型；失焦后再换回规范写法。
private struct TipTextField: View {
    let canonicalText: String
    let suffix: String?
    /// 宽度上限而不是定值：放大字号时可用宽度不够，输入框要能缩。
    let maxWidth: CGFloat
    let onEdit: (String) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("0.00", text: $draft)
                .font(.headline.weight(.semibold))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(maxWidth: maxWidth, alignment: .trailing)
                .focused($isFocused)
                .onChange(of: draft) { _, newValue in
                    guard isFocused else { return }
                    onEdit(newValue)
                }
                .onChange(of: isFocused) { _, focused in
                    if !focused { draft = canonicalText }
                }
                .onChange(of: canonicalText) { _, newValue in
                    guard !isFocused else { return }
                    draft = newValue
                }
                .onAppear { draft = canonicalText }
            if let suffix {
                Text(suffix)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
            }
        }
    }
}
