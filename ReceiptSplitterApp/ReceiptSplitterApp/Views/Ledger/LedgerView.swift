import SwiftUI

struct LedgerView: View {
    @State private var viewModel = LedgerViewModel()
    @State private var showAddPerson = false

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
                Button {
                    showAddPerson = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline)
                        .frame(width: 32, height: 32)
                        .background(.tint)
                        .foregroundStyle(.white)
                        .clipShape(Circle())
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .buttonStyle(.plain)
                .accessibilityLabel("添加成员")
            }
            .sheet(isPresented: $showAddPerson) {
                AddPersonSheet { name, themeColorHex in
                    viewModel.addPerson(name: name, themeColorHex: themeColorHex) != nil
                }
            }
        }
    }
}

private struct AddPersonSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selectedColorHex = "#AF52DE"

    let onSave: (String, String) -> Bool

    private let colorChoices = ["#FF3B30", "#34C759", "#AF52DE", "#FF9500", "#5AC8FA", "#FF2D55"]

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("姓名", text: $name)
                        .textInputAutocapitalization(.never)
                }

                Section("主题色") {
                    HStack(spacing: 12) {
                        ForEach(colorChoices, id: \.self) { colorHex in
                            Button {
                                selectedColorHex = colorHex
                            } label: {
                                Circle()
                                    .fill(Color(hex: colorHex))
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if selectedColorHex == colorHex {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("主题色")
                            .accessibilityValue(selectedColorHex == colorHex ? "已选择" : "")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("新增成员")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if onSave(name, selectedColorHex) {
                            dismiss()
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}
