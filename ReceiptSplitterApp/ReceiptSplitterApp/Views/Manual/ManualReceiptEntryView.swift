import SwiftUI
import ReceiptSplitterCore

struct ManualReceiptEntryView: View {
    @State private var merchantName = ""
    @State private var currency: Currency = .usd
    @State private var totalText = ""
    @State private var itemName = ""
    @State private var itemAmountText = ""

    var body: some View {
        Form {
            Section("账单") {
                TextField("商家", text: $merchantName)
                Picker("货币", selection: $currency) {
                    Text("USD").tag(Currency.usd)
                    Text("RMB").tag(Currency.rmb)
                }
                TextField("总额", text: $totalText)
                    .keyboardType(.decimalPad)
            }
            Section("项目") {
                TextField("项目名", text: $itemName)
                TextField("金额", text: $itemAmountText)
                    .keyboardType(.decimalPad)
                Button("添加项目") {}
            }
        }
        .navigationTitle("手动录入")
    }
}
