import SwiftUI
import ReceiptSplitterCore

struct ReceiptReviewView: View {
    @State var viewModel: ReceiptReviewViewModel

    var body: some View {
        Form {
            Section("小票") {
                TextField("商家", text: $viewModel.parsedReceipt.merchantName)
                Text(viewModel.parsedReceipt.currency.rawValue)
                if let message = viewModel.validationMessage {
                    Text(message)
                        .foregroundStyle(.red)
                }
            }
            Section("项目") {
                ForEach(Array(viewModel.parsedReceipt.items.enumerated()), id: \.offset) { _, item in
                    HStack {
                        Text(item.name)
                        Spacer()
                        Text(Money(minorUnits: item.amountMinor, currency: viewModel.parsedReceipt.currency).displayString)
                    }
                }
            }
        }
        .navigationTitle("校对小票")
        .toolbar {
            Button("下一步") {}
                .disabled(viewModel.validationMessage != nil)
        }
    }
}
