import SwiftUI
import ReceiptSplitterCore

/// 记一批货的结局：吃完了，还是剩了些扔了。
///
/// 做成**浮层卡片 + 背景虚化**，不是整页表单——这就是个一句话的问题，
/// 顶掉整个屏幕太重了，而且弹回来还得重新找刚才在列表里看的位置。
/// 浮层压在原地，背景还看得见，心理上是「在这条上补一句」，不是「跳去另一个界面」。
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
            // 底下的列表还看得出轮廓，浮层才「浮」得起来。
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
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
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
                    .foregroundStyle(AppTheme.negative)
                    .contentTransition(.numericText())
            }
            Slider(value: $wastedPercent, in: 5...100, step: 5)
                .tint(AppTheme.negative)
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
                    .foregroundStyle(AppTheme.onAccent)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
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
