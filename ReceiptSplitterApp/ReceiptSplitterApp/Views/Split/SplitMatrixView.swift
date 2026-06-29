import SwiftUI
import ReceiptSplitterCore

struct SplitMatrixView: View {
    @State var viewModel: SplitMatrixViewModel
    let ledgerViewModel: LedgerViewModel
    let onReceiptSaved: () -> Void
    @State private var manualShareDraft: ManualShareDraft?
    @State private var showAddPerson = false
    @State private var dragSelection: SplitDragSelection?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                splitHeader

                participantSection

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
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 92

    private var splitHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            Text("选择每个项目由谁承担")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
            Spacer()
            Button {
                showAddPerson = true
            } label: {
                Image(systemName: "plus")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.ink)
                    .frame(width: 40, height: 40)
                    .background(AppTheme.surfaceTint)
                    .clipShape(Circle())
                    .overlay {
                        Circle().stroke(AppTheme.line, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加成员")
        }
    }

    private var participantSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("本次参与人")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
                Spacer()
                Text("\(viewModel.activePeople.count)/\(viewModel.people.count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.quiet)
                    .monospacedDigit()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(viewModel.people) { person in
                        participantChip(person)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func participantChip(_ person: Person) -> some View {
        let isActive = viewModel.isParticipantActive(person)
        let color = Color(hex: person.themeColorHex)

        return Button {
            withAnimation(.snappy(duration: 0.25)) {
                viewModel.toggleParticipant(person)
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(isActive ? color : AppTheme.surfaceTint)
                    .frame(width: 18, height: 18)
                    .overlay {
                        if isActive {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                        } else {
                            Circle().stroke(AppTheme.line, lineWidth: 1)
                        }
                    }

                Text(person.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isActive ? AppTheme.ink : AppTheme.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background {
                Capsule().fill(isActive ? color.opacity(0.18) : AppTheme.surfaceTint)
            }
            .overlay {
                Capsule().stroke(isActive ? color.opacity(0.72) : AppTheme.line, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isActive ? "\(person.name)已参与本次分账" : "\(person.name)未参与本次分账")
    }

    /// One shared horizontal scroll keeps every person column vertically
    /// aligned across the header and all item rows.
    private var matrixCard: some View {
        HStack(alignment: .top, spacing: 0) {
            itemColumn
            Divider()
                .overlay(AppTheme.lineSoft)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(viewModel.activePeople) { person in
                        personColumn(person)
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
                    if let originalText = viewModel.itemOriginalText(for: item) {
                        Text(originalText)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.quiet)
                            .lineLimit(1)
                    }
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

    private func personColumn(_ person: Person) -> some View {
        VStack(spacing: 0) {
            personHeader(person)
            VStack(spacing: 0) {
                ForEach(viewModel.items) { item in
                    shareCell(person: person, item: item)
                        .frame(width: personColumnWidth, height: rowHeight)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(columnDragGesture(for: person))
        }
        .frame(width: personColumnWidth)
    }

    private func personHeader(_ person: Person) -> some View {
        let isAllSelected = viewModel.isParticipatingInAllItems(person: person)
        return Button {
            withAnimation(.snappy(duration: 0.25)) {
                viewModel.toggleAllItems(for: person)
            }
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(isAllSelected ? Color(hex: person.themeColorHex) : AppTheme.surfaceTint)
                    .frame(width: 34, height: 34)
                    .overlay {
                        Text(String(person.name.prefix(1)))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isAllSelected ? .white : AppTheme.muted)
                    }
                    .overlay {
                        Circle().stroke(isAllSelected ? Color(hex: person.themeColorHex) : AppTheme.line, lineWidth: 1)
                    }
                Text(person.name)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isAllSelected ? AppTheme.ink : AppTheme.muted)
                    .lineLimit(1)
            }
            .frame(width: personColumnWidth, height: headerHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("切换\(person.name)所有项目")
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

    private func columnDragGesture(for person: Person) -> some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .local)
            .onChanged { value in
                // Only an intentional vertical drag batch-selects: the vertical
                // travel must be sizable and clearly dominant over horizontal.
                // Otherwise it's a sideways swipe to browse people — let the
                // scroll view have it, so glancing across no longer flips cells.
                let horizontal = abs(value.translation.width)
                let vertical = abs(value.translation.height)
                guard vertical >= 18, vertical > horizontal * 1.5 else { return }
                updateDragSelection(for: person, locationY: value.location.y)
            }
            .onEnded { _ in
                dragSelection = nil
            }
    }

    private func updateDragSelection(for person: Person, locationY: CGFloat) {
        guard rowHeight > 0, locationY >= 0 else { return }
        let index = Int(locationY / rowHeight)
        guard viewModel.items.indices.contains(index) else { return }
        let item = viewModel.items[index]

        if dragSelection?.personId != person.id {
            dragSelection = SplitDragSelection(
                personId: person.id,
                targetSelection: !viewModel.isParticipating(person: person, in: item),
                touchedItemIds: []
            )
        }

        guard var selection = dragSelection,
              selection.personId == person.id,
              !selection.touchedItemIds.contains(item.id) else { return }

        withAnimation(.snappy(duration: 0.18)) {
            viewModel.setParticipation(person: person, for: item, isSelected: selection.targetSelection)
        }
        selection.touchedItemIds.insert(item.id)
        dragSelection = selection
    }

    private var summaryText: String {
        viewModel.activePeople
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

private struct SplitDragSelection {
    let personId: UUID
    let targetSelection: Bool
    var touchedItemIds: Set<UUID>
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
