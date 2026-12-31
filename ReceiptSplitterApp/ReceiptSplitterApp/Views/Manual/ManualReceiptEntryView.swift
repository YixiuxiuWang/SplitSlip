import SwiftUI
import ReceiptSplitterCore

struct ManualReceiptEntryView: View {
    let ledgerViewModel: LedgerViewModel
    let defaultCurrency: Currency
    let onReceiptSaved: () -> Void

    @State private var viewModel: ManualReceiptEntryViewModel
    @State private var receiptForReview: ParsedReceipt?
    @State private var showReview = false

    init(ledgerViewModel: LedgerViewModel, defaultCurrency: Currency, onReceiptSaved: @escaping () -> Void) {
        self.ledgerViewModel = ledgerViewModel
        self.defaultCurrency = defaultCurrency
        self.onReceiptSaved = onReceiptSaved
        _viewModel = State(initialValue: ManualReceiptEntryViewModel(currency: defaultCurrency))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                VStack(alignment: .leading, spacing: Space.md) {
                    CardHeader(icon: "doc.text", title: "账单", tint: AppTheme.primary) {
                        Picker("货币", selection: $viewModel.currency) {
                            Text("USD").tag(Currency.usd)
                            Text("RMB").tag(Currency.rmb)
                        }
                    }
                    field("商家", $viewModel.merchantName)
                    field("总额", $viewModel.totalText).keyboardType(.decimalPad)
                }.moduleCard()

                VStack(alignment: .leading, spacing: Space.md) {
                    CardHeader(icon: "list.bullet", title: "项目", tint: AppTheme.primary)
                    field("项目名", $viewModel.itemName)
                    field("金额", $viewModel.itemAmountText).keyboardType(.decimalPad)
                    Button { _ = viewModel.addItem() } label: {
                        Label("添加项目", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
                    }
                }.moduleCard(light: true)

                if !viewModel.items.isEmpty {
                    VStack(alignment: .leading, spacing: Space.md) {
                        CardHeader(icon: "checkmark.circle", title: "已添加", tint: AppTheme.primary)
                        ForEach(Array(viewModel.items.enumerated()), id: \.offset) { index, item in
                            if index > 0 { RowRule(iconSize: 0) }
                            AdaptivePair(style: .amount) {
                                Text(item.name).frame(maxWidth: .infinity, alignment: .leading)
                                RowAmount(value: viewModel.displayString(for: item))
                            }
                        }
                    }.moduleCard()
                }
                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage).foregroundStyle(AppTheme.negative).moduleCard(light: true)
                }
            }
            .padding(Space.lg)
        }
        .glassTabBarClearance()
        .navigationTitle("手动录入")
        .toolbar {
            Button("校对") {
                if let receipt = viewModel.makeParsedReceipt() {
                    receiptForReview = receipt
                    showReview = true
                }
            }
        }
        .appScreenBackground()
        .tint(AppTheme.primary)
        .navigationDestination(isPresented: $showReview) {
            if let receipt = receiptForReview {
                ReceiptReviewView(
                    viewModel: ReceiptReviewViewModel(parsedReceipt: receipt),
                    ledgerViewModel: ledgerViewModel,
                    source: .manual,
                    onReceiptSaved: {
                        viewModel.reset()
                        receiptForReview = nil
                        showReview = false
                        onReceiptSaved()
                    }
                )
            }
        }
    }
    private func field(_ label: String, _ value: Binding<String>) -> some View {
        TextField(label, text: value, prompt: Text(label).foregroundColor(AppTheme.muted))
            .padding(Space.md)
            .background(AppTheme.surfaceTint, in: RoundedRectangle(cornerRadius: Radius.small))
    }
}
