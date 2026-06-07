import SwiftUI

struct LedgerView: View {
    @State private var viewModel = LedgerViewModel()

    var body: some View {
        NavigationStack {
            List {
                ForEach(viewModel.people) { person in
                    PersonBalanceCard(
                        person: person,
                        usdMinor: viewModel.balances[person.id]?.usd ?? 0,
                        rmbMinor: viewModel.balances[person.id]?.rmb ?? 0
                    )
                }
            }
            .navigationTitle("账本")
            .toolbar {
                Button(action: {}) { Image(systemName: "plus.circle.fill") }
            }
        }
    }
}
