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

                matrixCard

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
        .sensoryFeedback(.selection, trigger: viewModel.shares)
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

    @ScaledMetric(relativeTo: .subheadline) private var itemColumnWidth: CGFloat = 124
    @ScaledMetric(relativeTo: .caption) private var personColumnWidth: CGFloat = 78
    @ScaledMetric(relativeTo: .caption) private var headerHeight: CGFloat = 76
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 72

    /// One shared horizontal scroll keeps every person column vertically
    /// aligned across the header and all item rows.
    private var matrixCard: some View {
        HStack(alignment: .top, spacing: 0) {
            itemColumn
            Divider()
                .overlay(AppTheme.lineSoft)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(spacing: 0) {
                    personHeaderRow
                    ForEach(viewModel.items) { item in
                        HStack(spacing: 0) {
                            ForEach(viewModel.people) { person in
                                shareCell(person: person, item: item)
                                    .frame(width: personColumnWidth, height: rowHeight)
                            }
                        }
                    }
                }
            }
        }
        .appCard(cornerRadius: 24, padding: 14)
    }

    private var itemColumn: some View {
        VStack(spacing: 0) {
            Text("项目")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.muted)
                .frame(width: itemColumnWidth, height: headerHeight, alignment: .leading)
            ForEach(viewModel.items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.ink)
                        .lineLimit(2)
                    Text(viewModel.itemAmountDisplayString(for: item))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.muted)
                        .monospacedDigit()
                }
                .frame(width: itemColumnWidth, height: rowHeight, alignment: .leading)
            }
        }
        .padding(.trailing, 8)
    }

    private var personHeaderRow: some View {
        HStack(spacing: 0) {
            ForEach(viewModel.people) { person in
                VStack(spacing: 6) {
                    Circle()
                        .fill(Color(hex: person.themeColorHex))
                        .frame(width: 34, height: 34)
                        .overlay {
                            Text(String(person.name.prefix(1)))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                        }
                    Text(person.name)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.muted)
                        .lineLimit(1)
                }
                .frame(width: personColumnWidth, height: headerHeight)
            }

            Button {
                showAddPerson = true
            } label: {
                Image(systemName: "plus")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.ink)
                    .frame(width: 38, height: 38)
                    .background(AppTheme.surfaceTint)
                    .clipShape(Circle())
                    .overlay {
                        Circle().stroke(AppTheme.line, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加成员")
            .frame(width: personColumnWidth, height: headerHeight)
        }
    }

    private func shareCell(person: Person, item: ReceiptItem) -> some View {
        let amount = viewModel.shareAmountDisplayString(itemId: item.id, personId: person.id)
        let isSelected = amount != nil
        return VStack(spacing: 5) {
            Button {
                withAnimation(.snappy(duration: 0.25)) {
                    viewModel.toggle(person: person, for: item)
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(isSelected ? Color(hex: person.themeColorHex) : AppTheme.surfaceTint)
                        .frame(width: 36, height: 36)
                        .overlay {
                            Circle().stroke(isSelected ? Color(hex: person.themeColorHex) : AppTheme.line, lineWidth: 1)
                        }
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            }
            .buttonStyle(.plain)

            Button {
                if let amount {
                    manualShareDraft = ManualShareDraft(item: item, person: person, amountText: amount)
                } else {
                    withAnimation(.snappy(duration: 0.25)) {
                        viewModel.toggle(person: person, for: item)
                    }
                }
            } label: {
                Text(amount ?? "-")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isSelected ? Color(hex: person.themeColorHex) : AppTheme.quiet)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: personColumnWidth - 8, height: 22)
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
