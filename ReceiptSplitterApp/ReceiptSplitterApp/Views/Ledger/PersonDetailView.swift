import SwiftUI
import ReceiptSplitterCore

struct PersonDetailView: View {
    let person: Person
    let usdMinor: Int
    let rmbMinor: Int
    @State private var showSettlement = false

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
                showSettlement = true
            }
        }
        .sheet(isPresented: $showSettlement) {
            SettlementSheet(
                viewModel: SettlementViewModel(
                    currency: settlementCurrency,
                    maxAmountMinor: settlementMaxAmountMinor
                )
            )
        }
    }

    private var settlementCurrency: Currency {
        usdMinor != 0 ? .usd : .rmb
    }

    private var settlementMaxAmountMinor: Int {
        settlementCurrency == .usd ? usdMinor : rmbMinor
    }
}
