import SwiftUI
import ReceiptSplitterCore

/// 浮动定期账单的待填金额列表。不走录入页底部那个单槽草稿——那个绑的是
/// 正在解析的 OCR 票，塞进去会跟拍照流程打架。
struct PendingRecurringAmountsView: View {
    let ledgerViewModel: LedgerViewModel

    private var entries: [PendingRecurringAmountEntry] {
        ledgerViewModel.pendingRecurringAmountEntries.sorted { $0.occurrence < $1.occurrence }
    }

    var body: some View {
        List {
            ForEach(entries) { entry in
                PendingRecurringAmountRow(entry: entry, ledgerViewModel: ledgerViewModel)
                    .listRowBackground(AppTheme.surface)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("待填金额")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(AppTheme.background)
        .overlay {
            if entries.isEmpty {
                EmptyStateView(
                    icon: "dollarsign.circle",
                    title: "没有待填的定期账单",
                    tint: AppTheme.paletteColor(AppTheme.warmHex)
                )
                .moduleCard(light: true).padding(Space.lg)
            }
        }
    }
}

private struct PendingRecurringAmountRow: View {
    let entry: PendingRecurringAmountEntry
    let ledgerViewModel: LedgerViewModel
    @State private var amountText = ""
    @State private var errorMessage: String?

    private var bill: RecurringBill? {
        ledgerViewModel.recurringBills.first { $0.id == entry.billId }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(bill?.displayName ?? "定期账单")
                        .font(.subheadline.weight(.semibold))
                    Text(AppDateFormat.civilDay(entry.occurrence))
                        .font(.caption)
                        .foregroundStyle(AppTheme.muted)
                }
                Spacer()
                Text("待填")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppTheme.chipTint)
                    .clipShape(Capsule())
            }

            AdaptiveHStack(spacing: Space.md, alignment: .center) {
                TextField("金额", text: $amountText, prompt: Text("金额").foregroundColor(AppTheme.muted))
                    .keyboardType(.decimalPad)
                    .padding(Space.md)
                    .background(AppTheme.surfaceTint, in: RoundedRectangle(cornerRadius: Radius.small))
                Button("入账") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.primary)
                .foregroundStyle(AppTheme.onAccent)
                .disabled(amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(AppTheme.negative)
            }
        }
        .padding(.vertical, 6)
    }

    private func submit() {
        guard let amountMinor = RecurringBillMaterializer.parseAmountMinor(from: amountText), amountMinor > 0 else {
            errorMessage = "请输入有效金额"
            return
        }
        // 只接受用户刚填的数。上一期多少、模板里有没有金额，这里都不看。
        if ledgerViewModel.fillPendingRecurringAmount(entryId: entry.id, amountMinor: amountMinor) {
            errorMessage = nil
            amountText = ""
        } else {
            errorMessage = "入账失败"
        }
    }
}
