import SwiftUI
import ReceiptSplitterCore

struct SplitMatrixView: View {
    @State var viewModel: SplitMatrixViewModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("项目 / 总价")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: 44)
                ForEach(viewModel.items) { item in
                    VStack(alignment: .leading) {
                        Text(item.name)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        Text(Money(minorUnits: item.amountMinor, currency: .usd).displayString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 132, height: 60, alignment: .leading)
                }
            }
            .padding(.leading)
            Divider()
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(viewModel.people) { person in
                            Text(person.name)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .frame(width: 84, height: 44)
                        }
                        Image(systemName: "plus.circle.fill")
                            .frame(width: 84, height: 44)
                            .accessibilityLabel("Add person")
                    }
                    ForEach(viewModel.items) { item in
                        HStack(spacing: 0) {
                            ForEach(viewModel.people) { person in
                                Button {
                                    viewModel.toggle(person: person, for: item)
                                } label: {
                                    if let amount = viewModel.shareAmount(itemId: item.id, personId: person.id) {
                                        Text(Money(minorUnits: amount, currency: .usd).displayString)
                                            .font(.caption)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(Color(hex: person.themeColorHex).opacity(0.16))
                                            .clipShape(Capsule())
                                    } else {
                                        Image(systemName: "plus")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .frame(width: 84, height: 60)
                                .accessibilityLabel("\(person.name), \(item.name)")
                            }
                            Color.clear
                                .frame(width: 84, height: 60)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .navigationTitle("分配项目")
    }
}
