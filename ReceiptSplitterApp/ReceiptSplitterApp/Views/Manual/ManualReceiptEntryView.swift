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
        Form {
            Section("账单") {
                TextField("商家", text: $viewModel.merchantName)
                Picker("货币", selection: $viewModel.currency) {
                    Text("USD").tag(Currency.usd)
                    Text("RMB").tag(Currency.rmb)
                }
                TextField("总额", text: $viewModel.totalText)
                    .keyboardType(.decimalPad)
            }
            Section("项目") {
                TextField("项目名", text: $viewModel.itemName)
                TextField("金额", text: $viewModel.itemAmountText)
                    .keyboardType(.decimalPad)
                Button("添加项目") {
                    _ = viewModel.addItem()
                }
            }

            if !viewModel.items.isEmpty {
                Section("已添加") {
                    ForEach(Array(viewModel.items.enumerated()), id: \.offset) { _, item in
                        HStack {
                            Text(item.name)
                            Spacer()
                            Text(viewModel.displayString(for: item))
                                .foregroundStyle(AppTheme.muted)
                        }
                    }
                }
            }

            if let errorMessage = viewModel.errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(AppTheme.negative)
                }
            }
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
        .scrollContentBackground(.hidden)
        .background(AppTheme.background)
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
}
