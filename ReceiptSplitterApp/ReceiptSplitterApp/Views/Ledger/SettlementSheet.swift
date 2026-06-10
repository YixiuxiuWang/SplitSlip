import SwiftUI
import ReceiptSplitterCore

struct SettlementSheet: View {
    @State var viewModel: SettlementViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("记录结清")
                        .font(.largeTitle.weight(.bold))
                    Text("可清零，也可以只抵扣一部分")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.muted)
                }

                VStack(alignment: .leading, spacing: 14) {
                    Text("金额")
                        .font(.headline)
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
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .appCard(cornerRadius: 24, padding: 18)

                Spacer()

                Button("保存") {
                    if viewModel.save() {
                        dismiss()
                    }
                }
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(viewModel.canSave ? AppTheme.primary : AppTheme.quiet.opacity(0.35))
                .foregroundStyle(.white)
                .clipShape(Capsule())
                .disabled(!viewModel.canSave)
            }
            .padding(24)
            .appScreenBackground()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
