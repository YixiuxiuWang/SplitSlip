import SwiftUI
import ReceiptSplitterCore

struct SplitMatrixView: View {
    @State var viewModel: SplitMatrixViewModel
    let ledgerViewModel: LedgerViewModel
    let onReceiptSaved: () -> Void
    @State private var manualShareDraft: ManualShareDraft?
    @State private var showAddPerson = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("选择每个项目由谁承担")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)

                peopleRail

                LazyVStack(spacing: 14) {
                    ForEach(viewModel.items) { item in
                        splitRow(for: item)
                    }
                }

                if !summaryText.isEmpty {
                    Text(summaryText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                        .background(AppTheme.chipTint)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(AppTheme.line, lineWidth: 1)
                        }
                }

                saveButton
            }
            .padding(24)
        }
        .appScreenBackground()
        .navigationTitle("分账")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAddPerson) {
            AddPersonSheet { name, themeColorHex in
                guard let person = ledgerViewModel.addPerson(name: name, themeColorHex: themeColorHex) else {
                    return false
                }
                viewModel.addPerson(person)
                return true
            }
        }
        .sheet(item: $manualShareDraft) { draft in
            ManualShareAmountSheet(draft: draft, currency: viewModel.currency) { text in
                if viewModel.updateManualShareAmount(item: draft.item, person: draft.person, text: text) {
                    manualShareDraft = nil
                    return true
                }
                return false
            }
        }
    }

    private var peopleRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(viewModel.people) { person in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(hex: person.themeColorHex))
                            .frame(width: 22, height: 22)
                        Text(person.name)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(AppTheme.surface)
                    .clipShape(Capsule())
                    .overlay {
                        Capsule().stroke(AppTheme.line, lineWidth: 1)
                    }
                }

                Button {
                    showAddPerson = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(AppTheme.ink)
                        .frame(width: 42, height: 42)
                        .background(AppTheme.surface)
                        .clipShape(Circle())
                        .overlay {
                            Circle().stroke(AppTheme.line, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加成员")
            }
        }
    }

    private func splitRow(for item: ReceiptItem) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.name)
                    .font(.headline)
                    .foregroundStyle(AppTheme.ink)
                    .lineLimit(2)
                Text(viewModel.itemAmountDisplayString(for: item))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(viewModel.people) { person in
                        shareButton(person: person, item: item)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(width: 190)
        }
        .appCard(cornerRadius: 24, padding: 18)
    }

    private func shareButton(person: Person, item: ReceiptItem) -> some View {
        let amount = viewModel.shareAmountDisplayString(itemId: item.id, personId: person.id)
        let isSelected = amount != nil
        return VStack(spacing: 5) {
            Button {
                viewModel.toggle(person: person, for: item)
            } label: {
                ZStack {
                    Circle()
                        .fill(isSelected ? Color(hex: person.themeColorHex) : AppTheme.surfaceTint)
                        .frame(width: 38, height: 38)
                        .overlay {
                            Circle().stroke(isSelected ? Color(hex: person.themeColorHex) : AppTheme.line, lineWidth: 1)
                        }
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)

            Button {
                if let amount {
                    manualShareDraft = ManualShareDraft(item: item, person: person, amountText: amount)
                } else {
                    viewModel.toggle(person: person, for: item)
                }
            } label: {
                Text(amount ?? "-")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isSelected ? Color(hex: person.themeColorHex) : AppTheme.quiet)
                    .monospacedDigit()
                    .frame(width: 58, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityLabel("\(person.name), \(item.name)")
    }

    private var summaryText: String {
        viewModel.people
            .filter { !$0.isSelf }
            .compactMap { person -> String? in
                let amount = viewModel.totalShareAmount(for: person.id)
                guard amount != 0 else { return nil }
                let money = Money(minorUnits: abs(amount), currency: viewModel.currency).displayString
                return amount > 0 ? "\(person.name) 欠我 \(money)" : "我欠 \(person.name) \(money)"
            }
            .joined(separator: " · ")
    }

    private var saveButton: some View {
        VStack(spacing: 8) {
            Button(viewModel.isEditingExistingReceipt ? "保存修改" : "保存入账") {
                saveSplit()
            }
            .font(.headline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(canSave ? AppTheme.primary : AppTheme.quiet.opacity(0.35))
            .foregroundStyle(.white)
            .clipShape(Capsule())
            .disabled(!canSave)

            if !canSave {
                Text("每个项目至少选择一个承担人")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }
        }
    }

    private var canSave: Bool {
        viewModel.receipt != nil &&
        !viewModel.items.isEmpty &&
        viewModel.items.allSatisfy { item in
            viewModel.shares.contains { $0.receiptItemId == item.id }
        }
    }

    private func saveSplit() {
        guard let receipt = viewModel.receipt else { return }
        if viewModel.isEditingExistingReceipt {
            var updatedReceipt = receipt
            updatedReceipt.updatedAt = .now
            ledgerViewModel.updateReceipt(updatedReceipt, items: viewModel.items, shares: viewModel.shares)
        } else {
            ledgerViewModel.recordReceipt(receipt, items: viewModel.items, shares: viewModel.shares)
        }
        onReceiptSaved()
    }
}

private struct ManualShareDraft: Identifiable {
    let item: ReceiptItem
    let person: Person
    let amountText: String

    var id: String {
        "\(item.id.uuidString)-\(person.id.uuidString)"
    }
}

private struct ManualShareAmountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: ManualShareDraft
    let currency: Currency
    let onSave: (String) -> Bool

    @State private var amountText: String
    @State private var errorMessage: String?

    init(draft: ManualShareDraft, currency: Currency, onSave: @escaping (String) -> Bool) {
        self.draft = draft
        self.currency = currency
        self.onSave = onSave
        _amountText = State(initialValue: draft.amountText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(draft.person.name)
                        Spacer()
                        Text(Money(minorUnits: draft.item.amountMinor, currency: currency).displayString)
                            .foregroundStyle(AppTheme.muted)
                    }
                    TextField("0.00", text: $amountText)
                        .keyboardType(.decimalPad)
                        .monospacedDigit()
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(AppTheme.negative)
                    }
                }
            }
            .navigationTitle("自定义金额")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if onSave(amountText) {
                            dismiss()
                        } else {
                            errorMessage = "金额需在项目金额内，并保留可分配余额"
                        }
                    }
                }
            }
        }
    }
}
