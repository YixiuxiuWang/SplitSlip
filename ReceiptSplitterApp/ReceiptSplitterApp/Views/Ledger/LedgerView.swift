import SwiftUI

struct LedgerView: View {
    @State private var viewModel = LedgerViewModel()

    var body: some View {
        NavigationStack {
            List {
                ForEach(viewModel.people) { person in
                    NavigationLink {
                        PersonDetailView(person: person, viewModel: viewModel)
                    } label: {
                        PersonBalanceCard(
                            person: person,
                            usdMinor: viewModel.balances[person.id]?.usd ?? 0,
                            rmbMinor: viewModel.balances[person.id]?.rmb ?? 0
                        )
                    }
                }
            }
            .navigationTitle("账本")
            .toolbar {
                Button(action: {}) {
                    Image(systemName: "plus")
                        .font(.headline)
                        .frame(width: 32, height: 32)
                        .background(.tint)
                        .foregroundStyle(.white)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加成员")
            }
        }
    }
}
