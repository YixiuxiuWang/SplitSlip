import SwiftUI
import ReceiptSplitterCore

struct PersonDetailView: View {
    let person: Person
    let viewModel: LedgerViewModel
    @State private var showSettlement = false
    @State private var showCurrencySelection = false
    @State private var selectedSettlementCurrency: Currency = .usd

    var body: some View {
        List {
            Section("未结账款") {
                HStack {
                    Text("USD")
                    Spacer()
                    Text(Money(minorUnits: usdMinor, currency: .usd).displayString)
                }
                HStack {
                    Text("RMB")
                    Spacer()
                    Text(Money(minorUnits: rmbMinor, currency: .rmb).displayString)
                }
            }
            Section("明细") {
                ContentUnavailableView("暂无明细", systemImage: "doc.text.magnifyingglass")
            }
        }
        .navigationTitle(person.name)
        .toolbar {
            Button("结清") {
                startSettlement()
            }
            .disabled(usdMinor == 0 && rmbMinor == 0)
        }
        .confirmationDialog("选择结清币种", isPresented: $showCurrencySelection, titleVisibility: .visible) {
            if usdMinor != 0 {
                Button("USD") {
                    presentSettlement(currency: .usd)
                }
            }
            if rmbMinor != 0 {
                Button("RMB") {
                    presentSettlement(currency: .rmb)
                }
            }
        }
        .sheet(isPresented: $showSettlement) {
            SettlementSheet(
                viewModel: SettlementViewModel(
                    currency: selectedSettlementCurrency,
                    maxAmountMinor: settlementMaxAmountMinor(for: selectedSettlementCurrency)
                ) { amountMinor in
                    viewModel.recordSettlement(person: person, currency: selectedSettlementCurrency, amountMinor: amountMinor)
                }
            )
        }
    }

    private func startSettlement() {
        switch (hasUSDBalance, hasRMBBalance) {
        case (true, true):
            showCurrencySelection = true
        case (true, false):
            presentSettlement(currency: .usd)
        case (false, true):
            presentSettlement(currency: .rmb)
        case (false, false):
            break
        }
    }

    private func presentSettlement(currency: Currency) {
        selectedSettlementCurrency = currency
        showSettlement = true
    }

    private func settlementMaxAmountMinor(for currency: Currency) -> Int {
        SettlementViewModel.absoluteMinorUnits(currency == .usd ? usdMinor : rmbMinor)
    }

    private var usdMinor: Int {
        viewModel.balances[person.id]?.usd ?? 0
    }

    private var rmbMinor: Int {
        viewModel.balances[person.id]?.rmb ?? 0
    }

    private var hasUSDBalance: Bool {
        usdMinor != 0
    }

    private var hasRMBBalance: Bool {
        rmbMinor != 0
    }
}
