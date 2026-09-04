import SwiftUI
import ReceiptSplitterCore

/// 冰箱库存的甘特式时间轴（Asana Timeline 那种）：
/// 左边固定商品名列，右边是一张**按天铺开、可横向滚动**的日期画布，
/// 每批货是一根落在网格上的条子，从买进来那天画到吃完那天。
///
/// ## 为什么是「点选之后再拖」
///
/// 画布本身要横向滚动，条子又要横向拖——两个手势同轴，必冲突。
/// 这个工程之前在分账页栽过两次（长按/零距离 drag 把 ScrollView 的滚动饿死，
/// 最后下沉 UIKit 才解决），不想再打一遍那场仗。
///
/// 所以改成**分模式**：先点条子选中，选中期间横向滚动关掉、把手出现，
/// 拖完点空白处取消选中，滚动恢复。两个手势永远不同时在场，
/// 不存在仲裁问题；小屏上先选中再微调本来也更好按。
struct StockTimeline: View {
    let batches: [PantryStockBatch]
    var now: Date = .now
    let onOpenDetail: (PantryStockBatch) -> Void
    let onFinishDateChanged: (PantryStockBatch, Date) -> Void

    private static let todayAnchor = "timeline.today"
    private static func endAnchor(_ id: UUID) -> String { "timeline.end.\(id)" }

    /// 正在拖的是哪一根。有值 = 拖拽已经赢得手势，这期间冻结横向滚动。
    @State private var dragging: UUID?
    /// 拖动中的像素偏移，松手才写回。
    @State private var dragOffset: CGFloat = 0

    private let dayWidth: CGFloat = 30
    private let rowHeight: CGFloat = 38
    private let barHeight: CGFloat = 26
    private let nameColumnWidth: CGFloat = 88
    private let rulerHeight: CGFloat = 40

    private var calendar: Calendar { Calendar.current }
    private var today: Date { calendar.startOfDay(for: now) }

    // MARK: - 时间窗

    private var startDate: Date {
        let earliest = batches.map(\.purchasedAt).min() ?? today
        return calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: earliest))!
    }

    private var endDate: Date {
        let latest = batches.compactMap(\.finishAt).max() ?? today
        return calendar.date(byAdding: .day, value: 5, to: calendar.startOfDay(for: max(latest, today)))!
    }

    private var dayCount: Int {
        max(7, (calendar.dateComponents([.day], from: startDate, to: endDate).day ?? 7) + 1)
    }

    private var days: [Date] {
        (0..<dayCount).compactMap { calendar.date(byAdding: .day, value: $0, to: startDate) }
    }

    private var canvasWidth: CGFloat { CGFloat(dayCount) * dayWidth }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            nameColumn
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ruler
                        ZStack(alignment: .topLeading) {
                            gridlines
                            todayLine
                            VStack(spacing: 0) {
                                ForEach(batches) { batch in
                                    barRow(batch)
                                }
                            }
                            // 开屏定位用的锚点，贴在「今天」那一列上。
                            // 同样用布局摆位（见 barRow 的注释）。
                            HStack(spacing: 0) {
                                Color.clear.frame(width: x(for: today), height: 1)
                                Color.clear.frame(width: dayWidth, height: 1).id(Self.todayAnchor)
                                Spacer(minLength: 0)
                            }
                            .frame(width: canvasWidth)
                        }
                        .frame(width: canvasWidth, alignment: .leading)
                    }
                }
                // **只在真正拖起来之后**冻结横向滚动，不是选中期间。
                //
                // 原来是「先点选中 → 滚动冻结 → 拖把手」，为的是让两个横向手势
                // 永远不同时在场。但那意味着改一个日期要点两下再拖，
                // 而有了保质期默认值和批量确认之后，拖拽本来就退成少数场景了——
                // 为它付两步选中的代价不值。
                //
                // 现在把手常驻，手势交给 SwiftUI 仲裁：触摸落在 32pt 的把手上就是拖，
                // 落在别处就是滚。`dragging` 一旦有值说明拖拽已经赢了，
                // 这时才冻结滚动，免得中途被抢走。
                .scrollDisabled(dragging != nil)
                // 画布可能有好几个月宽，开屏必须停在**今天**附近——
                // 停在最左端看到的是几个月前，停在最右端（试过）则越过了所有条子，
                // 两种都是一片空白。
                .onAppear {
                    DispatchQueue.main.async {
                        proxy.scrollTo(Self.todayAnchor, anchor: .center)
                    }
                }
                // 拖动开始时把那根条子的**尾端**滚进视野。
                // 条子伸出屏幕右侧时把手在视野外，而拖拽期间滚动是冻结的——
                // 不滚过去就够不着。
                .onChange(of: dragging) { _, newValue in
                    guard let newValue else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(Self.endAnchor(newValue), anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - 左侧固定列

    private var nameColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(width: nameColumnWidth, height: rulerHeight)
            ForEach(batches) { batch in
                HStack(spacing: 4) {
                    // 小圆点用**满色**（不带状态透明度），左列就成了一张自带的图例
                    Circle()
                        .fill(AppTheme.pantryColor(for: batch.key))
                        .frame(width: 6, height: 6)
                    Text(batch.displayName)
                        .font(.caption2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(dragging == batch.id ? AppTheme.ink : AppTheme.muted)
                }
                .frame(width: nameColumnWidth, height: rowHeight, alignment: .leading)
            }
        }
        .frame(width: nameColumnWidth)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(AppTheme.muted.opacity(0.15))
                .frame(width: 1)
        }
    }

    // MARK: - 日期标尺

    private var ruler: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 上排：月份，只在每月第一天和最左端出现
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    Text(isMonthStart(day) ? monthLabel(day) : "")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.muted)
                        .frame(width: dayWidth, alignment: .leading)
                }
            }
            // 下排：日号，今天高亮
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    Text("\(calendar.component(.day, from: day))")
                        .font(.caption2)
                        .foregroundStyle(day == today ? AppTheme.primary : AppTheme.muted.opacity(0.7))
                        .frame(width: dayWidth)
                        .background {
                            if day == today {
                                Capsule().fill(AppTheme.chipTint).padding(.horizontal, 3)
                            }
                        }
                }
            }
        }
        .frame(height: rulerHeight, alignment: .bottom)
    }

    private func isMonthStart(_ day: Date) -> Bool {
        calendar.component(.day, from: day) == 1 || day == days.first
    }

    private func monthLabel(_ day: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月"
        return formatter.string(from: day)
    }

    // MARK: - 网格

    private var gridlines: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                let isWeekStart = calendar.component(.weekday, from: day) == calendar.firstWeekday
                Rectangle()
                    .fill(isWeekStart ? AppTheme.muted.opacity(0.16) : AppTheme.muted.opacity(0.06))
                    .frame(width: 1)
                    .frame(width: dayWidth, alignment: .leading)
                    .background {
                        // 周末浅浅铺一层，一眼能看出周的节奏
                        if isWeekend(day) { AppTheme.muted.opacity(0.04) }
                    }
            }
        }
        .frame(height: CGFloat(batches.count) * rowHeight)
    }

    private func isWeekend(_ day: Date) -> Bool {
        calendar.isDateInWeekend(day)
    }

    private var todayLine: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: x(for: today) + dayWidth / 2, height: 1)
            Rectangle()
                .fill(AppTheme.primary.opacity(0.5))
                .frame(width: 1.5, height: CGFloat(batches.count) * rowHeight)
            Spacer(minLength: 0)
        }
        .frame(width: canvasWidth)
        .allowsHitTesting(false)
    }

    // MARK: - 条子

    private func barRow(_ batch: PantryStockBatch) -> some View {
        let isSelected = dragging == batch.id
        let startX = x(for: batch.purchasedAt)
        let liveOffset = isSelected ? dragOffset : 0
        let baseWidth = x(for: batch.finishAt ?? today) + dayWidth - startX
        let barWidth = max(dayWidth * 0.6, baseWidth + liveOffset)

        // 用**真实布局宽度**摆条子，不用 `.offset`。
        // offset 只挪绘制不挪布局，ScrollViewReader 会按布局位置去定位——
        // 一开始用 offset，锚点全都算在 x=0 上，开屏永远停在画布最左边。
        return HStack(spacing: 0) {
            Color.clear.frame(width: startX, height: 1)

            ZStack(alignment: .trailing) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(barColor(batch))
                    .overlay {
                        // 只买过一次的没有复购周期，右端到底在哪并不知道，
                        // 用虚线边框说明「这根条子的长度是没依据的」。
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                isSelected ? AppTheme.primary
                                    : (batch.state == .unknownCycle
                                       ? AppTheme.pantryColor(for: batch.key).opacity(0.7) : .clear),
                                style: StrokeStyle(
                                    lineWidth: 2,
                                    dash: batch.state == .unknownCycle && !isSelected ? [4, 3] : []
                                )
                            )
                    }
                    .overlay(alignment: .leading) {
                        // 条子够宽就把名字写在里面，跟 Asana 一样
                        if barWidth > 64 {
                            Text(batch.displayName)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(barLabelColor(batch))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                        }
                    }
                    .frame(width: barWidth, height: barHeight)
                    // 一下就开面板。常见动作是「确认这批怎么没的」，
                    // 不该先花一次点击在「选中」这个中间状态上。
                    .onTapGesture { onOpenDetail(batch) }

                if batch.state != .confirmed { grabHandle(batch) }

                // 尾端锚点：选中时把把手滚进视野用。
                Color.clear.frame(width: 1, height: 1).id(Self.endAnchor(batch.id))
            }

            Spacer(minLength: 0)
        }
        .frame(width: canvasWidth, height: rowHeight)
    }

    /// 右端把手：只在选中之后出现。
    ///
    /// **只有右端可拖**——左端是买进来的日子，那是小票上的事实，不该改；
    /// 能改的只有「哪天吃完的」。
    private func grabHandle(_ batch: PantryStockBatch) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(AppTheme.primary)
            .frame(width: 8, height: barHeight + 8)
            .overlay {
                Capsule().fill(.white.opacity(0.9)).frame(width: 2, height: 10)
            }
            .contentShape(Rectangle().inset(by: -14))
            .offset(x: 5)
            .gesture(
                // 最小距离给到 6：把手常驻之后，手指落在它上面的轻微抖动
                // 不该立刻算成拖拽、把滚动冻住。真要拖，6pt 一下就过了。
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        if dragging != batch.id { dragging = batch.id }
                        dragOffset = value.translation.width
                    }
                    .onEnded { value in
                        let newX = x(for: batch.finishAt ?? today) + value.translation.width
                        onFinishDateChanged(batch, max(batch.purchasedAt, date(atX: newX)))
                        dragOffset = 0
                        dragging = nil
                    }
            )
            .accessibilityLabel("\(batch.displayName) 吃完的日子")
            .accessibilityHint("上下滑动调整")
            .accessibilityAdjustableAction { direction in
                guard let finish = batch.finishAt else { return }
                let delta = direction == .increment ? 1 : -1
                guard let moved = calendar.date(byAdding: .day, value: delta, to: finish) else { return }
                onFinishDateChanged(batch, max(batch.purchasedAt, moved))
            }
    }

    /// 颜色分两层含义，别混在一个通道里：
    /// **色相 = 是什么东西**（同一样东西永远同一个色，见 `AppTheme.pantryColor`），
    /// **深浅 = 什么状态**。原来两者都压在色相上，加了分色就得把状态挪开。
    private func barColor(_ batch: PantryStockBatch) -> Color {
        AppTheme.pantryColor(for: batch.key).opacity(stateOpacity(batch.state))
    }

    private func stateOpacity(_ state: PantryStockBatch.State) -> Double {
        switch state {
        case .inFridge: 0.95          // 还在，最实
        case .unknownCycle: 0.55      // 还在但不知道什么时候吃完，配虚线边
        case .confirmed: 0.4          // 确认吃完了
        case .presumedFinished: 0.18  // 推断早该吃完，最淡
        }
    }

    /// 条子里的名字：底色实的时候用白字，淡的时候白字看不清，换回墨色。
    private func barLabelColor(_ batch: PantryStockBatch) -> Color {
        batch.state == .inFridge ? .white : AppTheme.ink.opacity(0.75)
    }

    // MARK: - 坐标换算

    private func x(for date: Date) -> CGFloat {
        let days = calendar.dateComponents([.day], from: startDate,
                                           to: calendar.startOfDay(for: date)).day ?? 0
        return CGFloat(days) * dayWidth
    }

    private func date(atX x: CGFloat) -> Date {
        let dayIndex = Int((x / dayWidth).rounded()) - 1
        return calendar.date(byAdding: .day, value: max(0, dayIndex), to: startDate) ?? startDate
    }
}

/// 记一批货的结局：吃完了，还是剩了些扔了。
///
/// 做成**浮层卡片 + 背景虚化**，不是整页表单——这就是个一句话的问题，
/// 顶掉整个屏幕太重了，而且弹回来还得重新找刚才在时间轴上看的位置。
/// 浮层压在原地，背景还看得见，心理上是「在这根条子上补一句」，不是「跳去另一个界面」。
///
/// **默认就是「吃完了」**：绝大多数东西确实是吃完的，正常路径点开就能存，
/// 扔了才需要多动一下——那个滑杆平时收着。
struct StockOutcomePanel: View {
    @Environment(\.dismiss) private var dismiss
    let batch: PantryStockBatch
    let onSave: (PantryStockRecord) -> Void
    let onClear: () -> Void

    private enum Outcome: String, CaseIterable, Hashable {
        case finished
        case wasted

        var title: String {
            switch self {
            case .finished: "吃完了"
            case .wasted: "扔了一些"
            }
        }
    }

    @State private var outcome: Outcome
    @State private var finishedAt: Date
    @State private var wastedPercent: Double
    @State private var appeared = false

    init(batch: PantryStockBatch,
         onSave: @escaping (PantryStockRecord) -> Void,
         onClear: @escaping () -> Void) {
        self.batch = batch
        self.onSave = onSave
        self.onClear = onClear
        let wasted = NSDecimalNumber(decimal: batch.record?.wastedFraction ?? 0).doubleValue
        _outcome = State(initialValue: wasted > 0 ? .wasted : .finished)
        _finishedAt = State(initialValue: batch.record?.finishedAt ?? batch.finishAt ?? Date())
        _wastedPercent = State(initialValue: wasted > 0 ? wasted * 100 : 30)
    }

    private var accent: Color { AppTheme.pantryColor(for: batch.key) }

    var body: some View {
        ZStack {
            // 背景虚化 + 点一下关掉。用 material 而不是纯色蒙版，
            // 底下的时间轴还看得出轮廓，浮层才「浮」得起来。
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
                .opacity(appeared ? 1 : 0)
                .onTapGesture { close() }

            card
                .padding(.horizontal, 20)
                .scaleEffect(appeared ? 1 : 0.94)
                .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { appeared = true }
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(AppTheme.line.opacity(0.6))
            VStack(spacing: 18) {
                outcomePicker
                dateRow
                if outcome == .wasted { wasteSlider }
            }
            .padding(20)
            actions
        }
        .background(AppTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: AppTheme.ink.opacity(0.16), radius: 28, y: 12)
        .frame(maxWidth: 420)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(accent)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(batch.displayName)
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(AppDateFormat.monthDay(batch.purchasedAt) + " 买的")
                    if let grams = batch.grams {
                        Text("·")
                        Text("\(NSDecimalNumber(decimal: grams).doubleValue.formatted(.number.precision(.fractionLength(0)))) g")
                    }
                }
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
            }
            Spacer()
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.muted)
                    .frame(width: 30, height: 30)
                    .background(AppTheme.surfaceTint)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var outcomePicker: some View {
        PillSegmentedControl(
            values: Outcome.allCases,
            selection: $outcome.animation(.easeInOut(duration: 0.2)),
            title: \.title
        )
        .accessibilityLabel("这批怎么没的")
    }

    private var dateRow: some View {
        HStack {
            Text("哪天没的")
                .font(.subheadline)
            Spacer()
            DatePicker("", selection: $finishedAt, in: batch.purchasedAt...,
                       displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
                .environment(\.locale, AppDateFormat.locale)
        }
    }

    private var wasteSlider: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("扔掉了")
                    .font(.subheadline)
                Spacer()
                Text("\(Int(wastedPercent))%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .contentTransition(.numericText())
            }
            Slider(value: $wastedPercent, in: 5...100, step: 5)
                .tint(.orange)
            Text("攒够几个月就能算出你的浪费率，之后直接拿系数推，不用再一条条确认。")
                .font(.caption2)
                .foregroundStyle(AppTheme.muted)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                onSave(PantryStockRecord(
                    id: batch.record?.id ?? UUID(),
                    receiptItemId: batch.id,
                    finishedAt: finishedAt,
                    wastedFraction: outcome == .wasted ? Decimal(wastedPercent / 100) : 0
                ))
                close()
            } label: {
                Text("保存")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    // 主按钮固定用主题色，**不跟商品色走**：菠菜是橙色，
                    // 而橙色在这张卡里已经是「扔掉了」的警示色，
                    // 主操作跟警示同色会读成「确认扔掉」。
                    // 商品色只负责标身份（顶部那个圆点）。
                    .background(AppTheme.primary)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            if batch.record != nil {
                Button {
                    onClear()
                    close()
                } label: {
                    Text("撤销，回到按复购周期推断")
                        .font(.caption)
                        .foregroundStyle(AppTheme.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
    }

    private func close() {
        withAnimation(.easeIn(duration: 0.16)) { appeared = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { dismiss() }
    }
}
