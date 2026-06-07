import SwiftUI
import ReceiptSplitterCore

struct SettlementSheet: View {
    @State var viewModel: SettlementViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("结清") {
                    Text(viewModel.currency.rawValue)
                    TextField("金额", text: $viewModel.amountText)
                        .keyboardType(.decimalPad)
                }
            }
            .navigationTitle("记录结清")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if viewModel.save() {
                            dismiss()
                        }
                    }
                        .disabled(!viewModel.canSave)
                }
            }
        }
    }
}
