import SwiftUI

struct LedgerView: View {
    var body: some View {
        NavigationStack {
            List {
                ContentUnavailableView("还没有人员", systemImage: "person.crop.circle.badge.plus", description: Text("新建人员后会在这里显示未结账款"))
            }
            .navigationTitle("账本")
            .toolbar {
                Button(action: {}) {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
    }
}
