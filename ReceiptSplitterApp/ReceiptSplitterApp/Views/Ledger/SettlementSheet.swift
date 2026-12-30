import SwiftUI
import ReceiptSplitterCore

struct SettlementSheet: View {
    @State var viewModel: SettlementViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("记录结清")
                            .font(.largeTitle.weight(.bold))
                        Text("可清零，也可以只抵扣一部分")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.muted)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        AdaptiveHStack(alignment: .firstTextBaseline) {
                            Text("金额")
                                .font(.headline)
                            Spacer()
                            Text("待结清 \(Money(minorUnits: viewModel.maxAmountMinor, currency: viewModel.currency).displayString)")
                                .font(.fieldLabel)
                                .foregroundStyle(AppTheme.muted)
                                .monospacedDigit()
                        }
                        HStack {
                            Text(viewModel.currency.rawValue)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppTheme.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(AppTheme.chipTint)
                                .clipShape(Capsule())
                            TextField("金额", text: $viewModel.amountText)
                                .keyboardType(.decimalPad)
                                .font(.title.weight(.bold))
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                        }
                        .padding(14)
                        .background(AppTheme.surfaceTint)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))

                        HStack(spacing: 10) {
                            quickAmountChip("全额") { viewModel.applyFullAmount() }
                            quickAmountChip("一半") { viewModel.applyHalfAmount() }
                        }

                        settlementHint
                    }
                    .appCard(cornerRadius: Radius.card, padding: 18)

                    Button(viewModel.isFullSettlement ? "全额结清" : "部分结清") {
                        if viewModel.save() {
                            dismiss()
                        }
                    }
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 54)
                    .background(viewModel.canSave ? AppTheme.primary : AppTheme.quiet.opacity(0.35))
                    .foregroundStyle(AppTheme.onAccent)
                    .clipShape(Capsule())
                    .disabled(!viewModel.canSave)
                }
                .padding(24)
            }
            .appScreenBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var settlementHint: some View {
        if viewModel.exceedsMaxAmount {
            Label("不能超过待结清金额", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.negative)
        } else if viewModel.canSave {
            if viewModel.isFullSettlement {
                Label("保存后该成员清零", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(AppTheme.primary)
            } else {
                Label(
                    "部分结清，剩余 \(Money(minorUnits: viewModel.remainingAfterSaveMinor, currency: viewModel.currency).displayString)",
                    systemImage: "circle.lefthalf.filled"
                )
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.muted)
                .monospacedDigit()
            }
        }
    }

    private func quickAmountChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.fieldLabel)
            .foregroundStyle(AppTheme.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(AppTheme.chipTint)
            .clipShape(Capsule())
            .buttonStyle(.plain)
    }
}
