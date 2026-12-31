import SwiftUI
import UIKit
import ReceiptSplitterCore

enum SplitGrid {
    static func columns(width: CGFloat, count: Int) -> Int {
        guard width.isFinite, width > 0, count > 0 else { return 0 }
        return max(1, Int(min(CGFloat(count), width / (count <= 4 ? 44 : 52))))
    }

    static func index(at point: CGPoint, in frame: CGRect, count: Int) -> Int? {
        let cols = SplitGrid.columns(width: frame.width, count: count)
        guard cols > 0, frame.height > 0, frame.contains(point) else { return nil }
        let rows = 1 + (count - 1) / cols
        let col = Int((point.x - frame.minX) * CGFloat(cols) / frame.width)
        let row = Int((point.y - frame.minY) * CGFloat(rows) / frame.height)
        let index = row * cols + col
        return col < cols && index < count ? index : nil
    }

    struct Rows: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 52 * CGFloat(subviews.count)
            let cols = SplitGrid.columns(width: width, count: subviews.count)
            guard cols > 0 else { return .zero }
            let cell = ProposedViewSize(width: width / CGFloat(cols), height: nil)
            let height = subviews.map { $0.sizeThatFits(cell).height }.max() ?? 0
            return CGSize(width: width, height: height * CGFloat(1 + (subviews.count - 1) / cols))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let cols = SplitGrid.columns(width: bounds.width, count: subviews.count)
            guard cols > 0 else { return }
            let w = bounds.width / CGFloat(cols), h = bounds.height / CGFloat(1 + (subviews.count - 1) / cols)
            for (i, view) in subviews.enumerated() {
                let x = bounds.minX + CGFloat(i % cols) * w, y = bounds.minY + CGFloat(i / cols) * h
                view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .init(width: w, height: h))
            }
        }
    }
}

private struct FishOriginalKey: EnvironmentKey {
    static let defaultValue: FishGraph? = nil
}

extension EnvironmentValues {
    var fishOriginal: FishGraph? {
        get { self[FishOriginalKey.self] }
        set { self[FishOriginalKey.self] = newValue }
    }
}

/// Split editor. Interaction model:
/// - Tap a cell to toggle one person for one item. The whole cell is the target,
///   金额那颗胶囊也算在内——点按只有"勾选/取消"一个意思，不会误开金额编辑。
/// - Long-press (0.3s) then drag to paint: every cell the finger crosses is set
///   to the first cell's flipped state. Until the long press fires, all drags
///   belong to the scroll view, so scrolling can never flip cells by accident.
///   涂抹期间会临时按住"边缘拖拽返回"，否则从最左列往右涂会一边勾选一边退出。
/// - Long-press directly on a share amount opens the manual amount editor
///   instead of painting. 两者共用同一个长按，按坐标分流——再加一个 SwiftUI 手势
///   只会把滚动饿死（这块的历史教训见 PaintGestureHost）。
/// - The person header row is pinned while scrolling and shows each person's
///   running total, so long receipts never lose track of which column is whom.
struct SplitMatrixView: View {
    @State var viewModel: SplitMatrixViewModel
    let ledgerViewModel: LedgerViewModel
    @Environment(\.fishOriginal) private var original
    let onReceiptSaved: () -> Void
    @Environment(RecordViewModel.self) private var recording: RecordViewModel?
    @EnvironmentObject private var fishSession: FishManualSession
    @State private var savingPhoto = false
    @State private var photoError: String?
    @State private var manualShareDraft: ManualShareDraft?
    @State private var showAddPerson = false
    @State private var cellStripFrames: [UUID: CGRect] = [:]
    /// 每个已勾选格子里那颗金额胶囊的位置，用来判断长按是"改金额"还是"涂抹"。
    @State private var amountChipFrames: [ShareCellKey: CGRect] = [:]
    /// 吸顶人头栏和网格各自的全局位置，用来算出人头栏当前盖住了网格的哪一带。
    @State private var actionBarTop: CGFloat = .infinity
    @State private var headerBarGlobalFrame: CGRect = .zero
    @State private var gridGlobalOrigin: CGPoint = .zero
    /// 刚被涂抹翻过的格子，短暂屏蔽点按，避免抬手那一下把它又翻回去。
    @State private var justPaintedKeys: Set<PaintKey> = []
    @State private var paintState: PaintState?
    @State private var isPaintEngaged = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let gridSpaceName = "splitGrid"

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.lg, pinnedViews: [.sectionHeaders]) {
                VStack(alignment: .leading, spacing: Space.md) {
                    splitHeader
                    participantSection
                }
                .moduleCard()

                suggestionBanner

                Section {
                    matrixRows
                        .padding(.vertical, Space.md)
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: Radius.module))

                    if !summaryText.isEmpty {
                        Text(summaryText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 16)
                            .background(AppTheme.chipTint)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Radius.compact, style: .continuous)
                                    .stroke(AppTheme.line, lineWidth: 1)
                            }
                    }

                } header: {
                    if !viewModel.activePeople.isEmpty {
                        personHeaderBar
                    }
                }
            }
            .padding(Space.lg)
        }
        .actionBar {
            saveButton.background {
                GeometryReader { proxy in
                    Color.clear.preference(key: SaveBarTop.self, value: proxy.frame(in: .global).minY)
                }
            }
        }
        .onPreferenceChange(SaveBarTop.self) { actionBarTop = $0 }
        .glassTabBarClearance()
        .appScreenBackground()
        .navigationTitle("分账")
        .disabled(savingPhoto)
        .navigationBarBackButtonHidden(savingPhoto)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: viewModel.shares)
        .sensoryFeedback(.impact(weight: .medium), trigger: isPaintEngaged) { _, engaged in engaged }
        .sheet(isPresented: $showAddPerson) {
            AddPersonSheet { name, themeColorHex in
                guard let person = ledgerViewModel.addPerson(name: name, themeColorHex: themeColorHex) else {
                    return false
                }
                viewModel.addPerson(person)
                return true
            }
        }
        .sheet(item: $manualShareDraft) { draft in
            ManualShareAmountSheet(draft: draft, currency: viewModel.currency) { text in
                if viewModel.updateManualShareAmount(item: draft.item, person: draft.person, text: text) {
                    manualShareDraft = nil
                    return true
                }
                return false
            }
        }
    }

    private var splitHeader: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("选择每个项目由谁承担")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
                Text("点按勾选 · 长按拖动可批量勾选 · 长按金额可改钱")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.quiet)
            }
            Spacer()
            Button {
                showAddPerson = true
            } label: {
                AddButtonLabel()
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.ink)
                    .background(AppTheme.surfaceTint)
                    .clipShape(Circle())
                    .overlay {
                        Circle().stroke(AppTheme.line, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加成员")
        }
    }

    /// 预填必须自报家门。开局就替用户把钱分到了具体的人头上，这条提示（加上每行的
    /// "按上次"标签）是让人复核的入口，"全部均摊"是一键反悔的退路。
    @ViewBuilder
    private var suggestionBanner: some View {
        if let summary = viewModel.suggestionSummary {
            // 无障碍字号下换轴："全部均摊"四个字并排时会把提示语挤成一列两个字
            // （"已按 / 最近 / 几次…"）——这条提示是让人读懂预填干了什么的，读不通
            // 就等于没有。
            AdaptiveHStack(spacing: 10, alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primary)
                        .accessibilityHidden(true)
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("全部均摊") {
                    viewModel.applyEqualSplitToAllItems()
                }
                .font(.fieldLabel)
                .foregroundStyle(AppTheme.primary)
                .buttonStyle(.plain)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(AppTheme.chipTint, in: RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.compact, style: .continuous)
                    .stroke(AppTheme.line, lineWidth: 1)
            }
        }
    }

    private var participantSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("本次参与人")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.muted)
                Spacer()
                Text("\(viewModel.activePeople.count)/\(viewModel.people.count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.quiet)
                    .monospacedDigit()
            }

            // 横向滚动时允许长姓名占用整行，短姓名仍按实际宽度排列。
            GeometryReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(viewModel.people) { person in
                            participantChip(person, maxWidth: proxy.size.width)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
            .frame(height: dynamicTypeSize.isAccessibilitySize ? 62 : 46)
        }
    }

    private func participantChip(_ person: Person, maxWidth: CGFloat) -> some View {
        let isActive = viewModel.isParticipantActive(person)
        let color = AppTheme.paletteColor(person.themeColorHex)

        return Button {
            viewModel.toggleParticipant(person)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(isActive ? color : AppTheme.surfaceTint)
                    .frame(width: 18, height: 18)
                    .overlay {
                        if isActive {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(AppTheme.onAccent)
                        } else {
                            Circle().stroke(AppTheme.line, lineWidth: 1)
                        }
                    }

                Text(person.name)
                    .font(.fieldLabel)
                    .foregroundStyle(isActive ? AppTheme.ink : AppTheme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 12)
            .frame(height: dynamicTypeSize.isAccessibilitySize ? 60 : 44)
            .contentShape(Rectangle())
            .frame(maxWidth: maxWidth)
            .background {
                Capsule().fill(isActive ? color.opacity(0.18) : AppTheme.surfaceTint)
            }
            .overlay {
                Capsule().stroke(isActive ? color.opacity(0.72) : AppTheme.line, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isActive ? "\(person.name)已参与本次分账" : "\(person.name)未参与本次分账")
    }

    // MARK: - Pinned person header

    /// Sticky bar of the active people. Columns line up with the cell columns in
    /// every row below (same even distribution and horizontal padding), each
    /// showing a live running total. Tapping a person toggles them for all items.
    private var personHeaderBar: some View {
        SplitGrid.Rows {
            ForEach(viewModel.activePeople) { person in
                personHeaderCell(person)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, 8)
        .background(AppTheme.surfaceTint, in: RoundedRectangle(cornerRadius: Radius.small))
        .overlay(alignment: .bottom) { Divider().overlay(AppTheme.line) }
        // 吸顶后它会浮在网格上方，涂抹必须避开这一带——底下的格子用户看不见。
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: HeaderBarFramePreference.self, value: proxy.frame(in: .global))
            }
        }
        .onPreferenceChange(HeaderBarFramePreference.self) { headerBarGlobalFrame = $0 }
    }

    private func personHeaderCell(_ person: Person) -> some View {
        let isAllSelected = viewModel.isParticipatingInAllItems(person: person)
        let totalMinor = viewModel.totalShareAmount(for: person.id)
        return Button {
            viewModel.toggleAllItems(for: person)
        } label: {
            VStack(spacing: 3) {
                PersonAvatar(name: person.name, colorHex: person.themeColorHex, size: 32)
                    .overlay(alignment: .bottomTrailing) {
                        if isAllSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(AppTheme.onAccent, AppTheme.paletteColor(person.themeColorHex))
                                .background(Circle().fill(AppTheme.surface).padding(1))
                        }
                    }
                Text(person.name)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2, reservesSpace: viewModel.activePeople.count > 4)
                    .minimumScaleFactor(0.6)
                Text(totalMinor != 0 ? Money(minorUnits: totalMinor, currency: viewModel.currency).displayString : "–")
                    .font(.caption2)
                    .foregroundStyle(totalMinor != 0 ? AppTheme.muted : AppTheme.quiet)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .allowsTightening(true)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("切换\(person.name)所有项目")
        .accessibilityAddTraits(isAllSelected ? .isSelected : [])
        .accessibilityHint(isAllSelected ? "取消全选" : "选择全部项目")
        .accessibilityValue(Money(minorUnits: totalMinor, currency: viewModel.currency).displayString)
    }

    // MARK: - Item rows

    private var matrixRows: some View {
        VStack(spacing: 10) {
            if viewModel.activePeople.isEmpty {
                Text("先在上方选择本次参与人")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .background(AppTheme.surfaceTint, in: RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))
            } else {
                ForEach(viewModel.items) { item in
                    if item.id != viewModel.items.first?.id { RowRule(iconSize: 30).padding(.horizontal, Space.md) }
                    itemRow(item)
                }
            }
        }
        .coordinateSpace(name: Self.gridSpaceName)
        .onPreferenceChange(CellStripFramePreference.self) { cellStripFrames = $0 }
        // SwiftUI gestures (long-press or zero-distance drag, exclusive or
        // simultaneous) all starve the ScrollView pan on this grid. The paint
        // gesture therefore lives in UIKit: a UILongPressGestureRecognizer
        // attached to the enclosing UIScrollView, which UIKit arbitrates
        // against its own pan natively — scroll wins on movement, paint wins
        // on a 0.3s stationary hold.
        .onPreferenceChange(AmountChipFramePreference.self) { amountChipFrames = $0 }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: GridOriginPreference.self, value: proxy.frame(in: .global).origin)
            }
        }
        .onPreferenceChange(GridOriginPreference.self) { gridGlobalOrigin = $0 }
        .background {
            PaintGestureHost(
                onBegan: { point in
                    // 吸顶的人头栏浮在网格上方：手指按在它上面时，底下那一行是看不见
                    // 的，涂抹会改到用户根本没看到的格子。这一带不归涂抹管。
                    guard !isCoveredByChrome(point) else { return false }
                    // 按住金额＝改这一格的钱。它和涂抹共用同一个长按，靠"手指底下
                    // 是什么"分流，避免再引进一个会互相饿死的手势。
                    if let hit = amountChipHit(at: point) {
                        manualShareDraft = hit
                        return false
                    }
                    // 从折行末尾的空位或商品标题起手时，不应拖进相邻成员的格子涂抹。
                    guard cellHit(at: point) != nil else { return false }
                    viewModel.beginPaintSession()
                    isPaintEngaged = true
                    paint(at: point)
                    return true
                },
                onMoved: { point in
                    guard isPaintEngaged, !isCoveredByChrome(point) else { return }
                    paint(at: point)
                },
                onFinished: {
                    isPaintEngaged = false
                    // 这一笔涂过的格子先记下来：同一次触摸抬手时 SwiftUI 的点按还会再
                    // 触发一次，不挡住的话刚涂好的第一格会被当场翻回去，操作等于没做。
                    justPaintedKeys = paintState?.painted ?? []
                    paintState = nil
                    viewModel.endPaintSession()
                    Task {
                        try? await Task.sleep(for: .milliseconds(120))
                        justPaintedKeys = []
                    }
                }
            )
        }
    }

    /// 吸顶人头栏在网格坐标里的位置。两个 frame 都取自 SwiftUI 的 `.global`，
    /// 相减得到的是纯 SwiftUI 空间的偏移，不依赖"SwiftUI global 等于 UIKit window"。
    /// 人头栏没吸顶（滚到网格上方）时 y 为负。
    private var pinnedHeaderRect: CGRect {
        guard headerBarGlobalFrame != .zero else { return .zero }
        return headerBarGlobalFrame.offsetBy(dx: -gridGlobalOrigin.x, dy: -gridGlobalOrigin.y)
    }

    /// 这个点是不是落在"用户看不见"的那一片。
    ///
    /// 判的是天花板而不是矩形包含：人头栏底沿以上不止有人头栏本身，还有导航栏、
    /// 状态栏，以及已经滚上去被它们盖住的那几行网格。长按一旦 began，之后的
    /// `.changed` 不再做 hit-test，手指拖到屏幕最顶上照样报坐标——只挡住栏那一条，
    /// 栏上方那些同样看不见的格子还是会被静默刷掉。
    /// 人头栏没吸顶时 maxY 是负数，网格内的点一律大于它，不会误伤。
    private func isCoveredByChrome(_ point: CGPoint) -> Bool {
        // 长按拖动不会重新命中测试，底栏后面也不能继续勾选。
        if point.y + gridGlobalOrigin.y >= actionBarTop - Space.md { return true }
        let header = pinnedHeaderRect
        guard header != .zero else { return false }
        // 贴着下沿的半格也别涂。
        return point.y <= header.maxY + 4
    }

    private func itemRow(_ item: ReceiptItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // 无障碍字号下换轴：名字、"按上次"徽章、金额三样并排时，名字只剩一个字
            // （"手 …"），徽章竖成"按 / 上 / 次"，金额还会从中间断开成 "$13 / .49"。
            // 徽章留在名字这一侧，标准字号下的排布和以前一模一样。
            AdaptivePair(style: .amount, stacked: dynamicTypeSize.isAccessibilitySize) {
                HStack(alignment: .center, spacing: Space.sm) {
                    Text(ItemIconProvider.icon(forName: item.name, sourceLine: item.sourceLineReference))
                        .font(.system(size: 16))
                        .frame(width: 30, height: 30)
                        .background(AppTheme.surfaceTint, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.ink)
                            .lineLimit(2)
                        if let originalText = viewModel.itemOriginalText(for: item) {
                            Text(originalText)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AppTheme.quiet)
                                .lineLimit(1)
                        }
                        // 无障碍字号下徽章落到名字下面：跟名字并排的话，"按上次"
                        // 三个字要吃掉一半宽度，名字只剩"手冲咖…"。
                        if dynamicTypeSize.isAccessibilitySize {
                            prefillBadge(for: item)
                        }
                    }
                    if !dynamicTypeSize.isAccessibilitySize {
                        prefillBadge(for: item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RowAmount(value: viewModel.itemAmountDisplayString(for: item))
                    .foregroundStyle(AppTheme.muted)
            }

            if viewModel.isFixedAdjustment(item) {
                Text("按整张票计算，无需单独分摊")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            } else {
                cellStrip(for: item)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
        }
        .padding(Space.md)
    }

    @ViewBuilder
    private func prefillBadge(for item: ReceiptItem) -> some View {
        if viewModel.isPrefilledFromHistory(item) {
            Text("按上次")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(AppTheme.chipTint, in: Capsule())
                .fixedSize()
                .accessibilityLabel("按上次的分法预填，请核对")
        }
    }

    private func cellStrip(for item: ReceiptItem) -> some View {
        let showNames = viewModel.activePeople.count > 4
        return SplitGrid.Rows {
            ForEach(viewModel.activePeople) { person in
                shareCell(person: person, item: item)
                    .overlay(alignment: .topTrailing) {
                        if showNames {
                            Text(String(person.name.prefix(3)))
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 2)
                                .background(AppTheme.surface, in: Capsule())
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: CellStripFramePreference.self,
                    value: [item.id: proxy.frame(in: .named(Self.gridSpaceName))]
                )
            }
        }
    }

    private func shareCell(person: Person, item: ReceiptItem) -> some View {
        let isSelected = viewModel.isParticipating(person: person, in: item)
        let amountText = viewModel.shareAmountDisplayString(itemId: item.id, personId: person.id)
        let color = AppTheme.paletteColor(person.themeColorHex)

        return VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(isSelected ? color : AppTheme.surfaceTint)
                    .frame(width: 36, height: 36)
                    .overlay {
                        Circle().stroke(isSelected ? color : AppTheme.line, lineWidth: 1)
                    }
                Text(String(person.name.prefix(1)).uppercased())
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(isSelected ? AppTheme.onAccent : AppTheme.quiet)
            }
            if isSelected, let amountText {
                // 人物色移到胶囊底色上，数字本身用 ink。原来是拿人物色当 11pt 的
                // 字色铺在近白的 surfaceTint 上，原色板下对比度不足
                // 到 3.63:1，六个人全都过不了 AA 的 4.5:1——而这个数字正是分账页
                // 最该看清的东西。换成淡底 + 深字后最差也有 12:1，人物色的区分度
                // 反而更强（色块比字大），而且成员可以自定义任意颜色，这种写法对
                // 任何色相都成立。
                Text(amountText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.ink)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(color.opacity(0.18), in: Capsule())
                    // 这里不再挂点按：整格都是"勾选/取消"，点在数字上也一样。
                    // 改金额改成长按，由 PaintGestureHost 按坐标分流。
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: AmountChipFramePreference.self,
                                value: [
                                    ShareCellKey(itemId: item.id, personId: person.id):
                                        proxy.frame(in: .named(Self.gridSpaceName))
                                ]
                            )
                        }
                    }
                    .accessibilityHidden(true)
            } else {
                Text("–")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.quiet)
                    .padding(.vertical, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 62)
        .contentShape(Rectangle())
        .onTapGesture {
            // 长按一格原地松手时，UIKit 那边已经把它涂翻了，SwiftUI 的点按还会再
            // 触发一次——不挡住就等于白涂一场（震了、闪了、状态没变）。
            guard !justPaintedKeys.contains(PaintKey(itemId: item.id, personId: person.id)) else { return }
            viewModel.toggle(person: person, for: item)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(person.name)，\(item.name)")
        .accessibilityAction { viewModel.toggle(person: person, for: item) }
        // 金额胶囊本身已经 accessibilityHidden，把数字并进这里，否则读屏听不到钱。
        .accessibilityValue(isSelected ? "已选择\(amountText.map { "，\($0)" } ?? "")" : "未选择")
        .accessibilityAddTraits(.isButton)
        // 长按改金额对 VoiceOver 是不可发现的，给它一个显式动作。
        .accessibilityActions {
            if isSelected, let amountText {
                Button("编辑金额") {
                    manualShareDraft = ManualShareDraft(item: item, person: person, amountText: amountText)
                }
            }
        }
    }

    // MARK: - Paint gesture

    private func paint(at location: CGPoint) {
        guard let hit = cellHit(at: location) else { return }
        let key = PaintKey(itemId: hit.item.id, personId: hit.person.id)

        // The first cell decides the direction: painting always applies the
        // inverse of that cell's state to everything the finger crosses.
        if paintState == nil {
            paintState = PaintState(target: !viewModel.isParticipating(person: hit.person, in: hit.item))
        }
        guard var state = paintState, !state.painted.contains(key) else { return }

        viewModel.setParticipation(person: hit.person, for: hit.item, isSelected: state.target)
        state.painted.insert(key)
        paintState = state
    }

    /// 手指底下是不是某个已勾选格子的金额胶囊。胶囊很小，向外放宽一点点，
    /// 免得"明明按在数字上"却掉进涂抹。
    ///
    /// 先用和涂抹同一套列算法定出手指所在的那一格，再只认那一格的胶囊：放宽框
    /// 在窄列/大字号下会和邻列重叠，遍历字典"取第一个命中"是随机的——改到隔壁人
    /// 的钱，而等分时两人金额一模一样，界面上根本看不出来。
    private func amountChipHit(at location: CGPoint) -> ManualShareDraft? {
        guard let hit = cellHit(at: location) else { return nil }
        let key = ShareCellKey(itemId: hit.item.id, personId: hit.person.id)
        guard let frame = amountChipFrames[key], frame.insetBy(dx: -6, dy: -6).contains(location),
              let amountText = viewModel.shareAmountDisplayString(itemId: hit.item.id, personId: hit.person.id)
        else { return nil }
        return ManualShareDraft(item: hit.item, person: hit.person, amountText: amountText)
    }

    private func cellHit(at location: CGPoint) -> (item: ReceiptItem, person: Person)? {
        let people = viewModel.activePeople
        guard !people.isEmpty else { return nil }

        for (itemId, frame) in cellStripFrames {
            guard let index = SplitGrid.index(at: location, in: frame, count: people.count),
                  let item = viewModel.items.first(where: { $0.id == itemId }) else { continue }
            return (item, people[index])
        }
        return nil
    }

    // MARK: - Summary & save

    var summaryText: String {
        // When another member pays, only my own allocation is a debt to that payer.
        if let payerID = viewModel.receipt?.payerPersonId, payerID != ledgerViewModel.selfPerson.id {
            let mine = viewModel.totalShareAmount(for: ledgerViewModel.selfPerson.id)
            guard mine != 0,
                  let payer = ledgerViewModel.people.first(where: { $0.id == payerID }) else { return "" }
            let amount = Money(minorUnits: abs(mine), currency: viewModel.currency).displayString
            return mine > 0 ? "我欠 \(payer.name) \(amount)" : "\(payer.name) 欠我 \(amount)"
        }
        return viewModel.activePeople
            .filter { !$0.isSelf }
            .compactMap { person -> String? in
                let amount = viewModel.totalShareAmount(for: person.id)
                guard amount != 0 else { return nil }
                let money = Money(minorUnits: abs(amount), currency: viewModel.currency).displayString
                return amount > 0 ? "\(person.name) 欠我 \(money)" : "我欠 \(person.name) \(money)"
            }
            .joined(separator: " · ")
    }

    private var saveButton: some View {
        let issue = viewModel.saveIssue(in: ledgerViewModel)
        let canSave = issue == nil
        return VStack(spacing: 8) {
            Button(action: saveSplit) {
                Text(savingPhoto ? "正在核对小票…" : (viewModel.isEditingExistingReceipt ? "保存修改" : "保存入账"))
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .contentShape(Rectangle())
            }
            .background(canSave ? AppTheme.primary : AppTheme.quiet.opacity(0.35))
            .foregroundStyle(AppTheme.onAccent)
            .clipShape(Capsule())
            .disabled(!canSave)

            if let photoError {
                Text(photoError).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if let issue {
                Text(issue)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }
        }
    }

    private func saveSplit() {
        guard !savingPhoto, let receipt = viewModel.receipt,
              viewModel.saveIssue(in: ledgerViewModel) == nil else { return }
        guard ledgerViewModel.hasPersistentStore else {
            photoError = "请打开可保存的账本后再试。"
            return
        }
        var memberIssue: String? {
            ledgerViewModel.hasReceiptMembers(receipt, shares: viewModel.shares)
                ? nil : "付款人或分摊人已不在账本里，请重新选择。"
        }
        if viewModel.isEditingExistingReceipt {
            let changed = FishCopy.edit(original, current: FishGraph.read(receipt.id, in: ledgerViewModel.currentSnapshot))
            guard let original, changed == nil else { photoError = changed; return }
            var updatedReceipt = receipt
            updatedReceipt.updatedAt = .now
            guard ledgerViewModel.updateReceipt(updatedReceipt, items: viewModel.items, shares: viewModel.shares, original: original) else {
                photoError = memberIssue ?? "没能确认修改，请重新打开账本核对。"
                return
            }
        } else if (receipt.desktopRevision ?? 0) > 0 {
            guard let photo = recording?.desktopPhoto, photo.ticket.id == receipt.id else {
                photoError = "请返回录入页，重新收取这张小票。"
                return
            }
            guard !fishSession.busy else {
                photoError = "正在同步，请稍后再保存。"
                return
            }
            let items = viewModel.items
            let shares = viewModel.shares
            photoError = nil
            savingPhoto = true
            Task { @MainActor in
                defer { savingPhoto = false }
                do {
                    try await fishSession.run(.savePhoto(photo, receipt: receipt, items: items, shares: shares),
                                              on: ledgerViewModel)
                    finishSave()
                } catch FishDraftIssue.alreadyRecorded {
                    photoError = "这张小票已经处理过，请返回账本核对。"
                } catch FishDraftIssue.pairing, FishDraftIssue.changed {
                    photoError = "配对或小票有变，请返回录入页重新收取。"
                } catch FishDraftIssue.notPersisted {
                    photoError = "还不能确认手机是否已保存，请先核对账本。"
                } catch FishDraftIssue.conflict {
                    photoError = "请到设置里的「跟鱼同步」查看。"
                } catch {
                    photoError = "未能确认保存，请检查分账和连接后再试。"
                }
            }
            return
        } else {
            // Local OCR fallback can carry the request UUID with revision 0.
            // That protects against duplicate pickup but cannot prove a desktop save.
            var saved = false
            ledgerViewModel.recordReceipt(receipt, items: viewModel.items, shares: viewModel.shares) { saved = true }
            guard saved else {
                photoError = memberIssue ?? "没能确认保存，请先核对账本里是否已有这张小票。"
                return
            }
        }
        finishSave()
    }

    private func finishSave() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onReceiptSaved()
    }
}

// MARK: - Paint gesture (UIKit)

/// Invisible coordinate anchor for the paint gesture. It attaches a
/// UILongPressGestureRecognizer to the enclosing UIScrollView (not to itself),
/// letting UIKit arbitrate hold-vs-scroll natively. Locations are reported in
/// this view's coordinates, which match the grid space the cell frames use.
private struct PaintGestureHost: UIViewRepresentable {
    /// 返回 false 表示这一次长按不归涂抹管（例如按在金额上要改钱），
    /// 手势会立刻放手，滚动照常。
    let onBegan: (CGPoint) -> Bool
    let onMoved: (CGPoint) -> Void
    let onFinished: () -> Void

    func makeUIView(context: Context) -> PaintGestureAnchorView {
        let view = PaintGestureAnchorView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onBegan = onBegan
        view.onMoved = onMoved
        view.onFinished = onFinished
        return view
    }

    func updateUIView(_ uiView: PaintGestureAnchorView, context: Context) {
        uiView.onBegan = onBegan
        uiView.onMoved = onMoved
        uiView.onFinished = onFinished
    }
}

private final class PaintGestureAnchorView: UIView, UIGestureRecognizerDelegate {
    var onBegan: ((CGPoint) -> Bool)?
    var onMoved: ((CGPoint) -> Void)?
    var onFinished: (() -> Void)?

    private weak var scrollView: UIScrollView?
    private var recognizer: UILongPressGestureRecognizer?
    private var isPainting = false
    /// 涂抹期间被我们按住的手势（返回上一页的边缘拖拽）。只记我们真正关掉的那些，
    /// 结束时才不会把本来就禁用的手势误开回来。
    private var suspendedRecognizers: [UIGestureRecognizer] = []

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            teardown()
        } else {
            attachIfNeeded()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        attachIfNeeded()
    }

    private func attachIfNeeded() {
        guard recognizer == nil, window != nil else { return }
        var candidate = superview
        while let view = candidate, !(view is UIScrollView) {
            candidate = view.superview
        }
        guard let scroll = candidate as? UIScrollView else { return }

        let press = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
        press.minimumPressDuration = 0.3
        press.allowableMovement = 12
        // Never cancel SwiftUI's own touches: buttons and cell taps elsewhere
        // keep working even when a hold is recognized outside the grid.
        press.cancelsTouchesInView = false
        press.delegate = self
        scroll.addGestureRecognizer(press)
        scrollView = scroll
        recognizer = press
    }

    private func teardown() {
        if let recognizer, let scrollView {
            scrollView.removeGestureRecognizer(recognizer)
        }
        endPaintingIfNeeded()
        recognizer = nil
        scrollView = nil
    }

    @objc private func handlePress(_ press: UILongPressGestureRecognizer) {
        let point = press.location(in: self)
        switch press.state {
        case .began:
            // Holds outside the grid (save button, chips…) are not ours: reset
            // the recognizer and stay out of the way.
            guard bounds.contains(point) else {
                press.isEnabled = false
                press.isEnabled = true
                return
            }
            // 按在金额上是"改这一格的钱"，不是涂抹起手：让上层决定，它说不接管
            // 就立刻把滚动还回去，别占着这一轮手势。
            guard onBegan?(point) == true else {
                press.isEnabled = false
                press.isEnabled = true
                return
            }
            isPainting = true
            scrollView?.isScrollEnabled = false
            suspendCompetingRecognizers()
        case .changed:
            guard isPainting else { return }
            onMoved?(point)
        case .ended, .cancelled, .failed:
            endPaintingIfNeeded()
        default:
            break
        }
    }

    private func endPaintingIfNeeded() {
        guard isPainting else { return }
        isPainting = false
        scrollView?.isScrollEnabled = true
        resumeCompetingRecognizers()
        onFinished?()
    }

    /// 从最左边一列开始往右涂时，手指的横向位移同时喂给了导航控制器的"边缘拖拽
    /// 返回"，于是勾选和退出上一页同时发生。涂抹期间把它按住，松手再放开——
    /// 没在涂的时候右滑返回照常可用。
    private func suspendCompetingRecognizers() {
        var competing: [UIGestureRecognizer] = []
        if let popRecognizer = enclosingNavigationController?.interactivePopGestureRecognizer {
            competing.append(popRecognizer)
        }
        var ancestor: UIView? = self
        while let view = ancestor {
            competing.append(contentsOf: view.gestureRecognizers?.filter { $0 is UIScreenEdgePanGestureRecognizer } ?? [])
            ancestor = view.superview
        }
        suspendedRecognizers = competing.filter(\.isEnabled)
        for recognizer in suspendedRecognizers {
            recognizer.isEnabled = false
        }
    }

    private func resumeCompetingRecognizers() {
        for recognizer in suspendedRecognizers {
            recognizer.isEnabled = true
        }
        suspendedRecognizers = []
    }

    private var enclosingNavigationController: UINavigationController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController {
                return controller.navigationController
            }
            responder = current.next
        }
        return nil
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // 和滚动、点击都可以并存；唯独不能和"边缘拖拽返回"并存——那是同一个横向
        // 位移被解读成了两件事。
        !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
    }
}

// MARK: - Paint bookkeeping

private struct PaintKey: Hashable {
    let itemId: UUID
    let personId: UUID
}

/// 定位一个格子（哪个项目 × 哪个人）。
private struct ShareCellKey: Hashable {
    let itemId: UUID
    let personId: UUID
}

/// 每颗金额胶囊在网格坐标里的位置，长按分流要用。
private struct AmountChipFramePreference: PreferenceKey {
    static let defaultValue: [ShareCellKey: CGRect] = [:]

    static func reduce(value: inout [ShareCellKey: CGRect], nextValue: () -> [ShareCellKey: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// 吸顶人头栏的全局位置。它不在网格那个命名坐标空间里（是 Section header，
/// 不是 Section 内容的后代），所以只能走 `.global` 再和网格原点相减。
private struct SaveBarTop: PreferenceKey {
    static let defaultValue = CGFloat.infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = min(value, nextValue())
    }
}

private struct HeaderBarFramePreference: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// 网格自身的全局原点，用来把人头栏的全局矩形换算进网格坐标。
private struct GridOriginPreference: PreferenceKey {
    static let defaultValue: CGPoint = .zero

    static func reduce(value: inout CGPoint, nextValue: () -> CGPoint) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

private struct PaintState {
    let target: Bool
    var painted: Set<PaintKey> = []
}

/// Reports each item row's cell-strip frame (in grid space) so the paint
/// gesture can map a finger location to a (item, person) cell.
private struct CellStripFramePreference: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct ManualShareDraft: Identifiable {
    let item: ReceiptItem
    let person: Person
    let amountText: String

    var id: String {
        "\(item.id.uuidString)-\(person.id.uuidString)"
    }
}

struct ManualShareAmountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: ManualShareDraft
    let currency: Currency
    let onSave: (String) -> Bool

    @State private var amountText: String
    @State private var errorMessage: String?

    init(draft: ManualShareDraft, currency: Currency, onSave: @escaping (String) -> Bool) {
        self.draft = draft
        self.currency = currency
        self.onSave = onSave
        _amountText = State(initialValue: draft.amountText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(draft.person.name)
                        Spacer()
                        Text(Money(minorUnits: draft.item.amountMinor, currency: currency).displayString)
                            .foregroundStyle(AppTheme.muted)
                    }
                    TextField("0.00", text: $amountText)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                }
                .listRowBackground(AppTheme.surface)

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(AppTheme.negative)
                    }
                    .listRowBackground(AppTheme.surface)
                }
            }
            .navigationTitle("自定义金额")
            .navigationBarTitleDisplayMode(.inline)
            .moduleForm()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if onSave(amountText) {
                            dismiss()
                        } else {
                            errorMessage = "金额需在项目金额内，并保留可分配余额"
                        }
                    }
                }
            }
        }
    }
}
