import SwiftUI
import ReceiptSplitterCore

struct ParticipantSelectionView: View {
    let ledgerViewModel: LedgerViewModel
    let onReceiptSaved: () -> Void
    let makeSplitViewModel: ([Person]) -> SplitMatrixViewModel

    @State private var selectedIds: Set<UUID>
    @State private var showAddPerson = false
    @State private var showSplit = false

    init(
        ledgerViewModel: LedgerViewModel,
        onReceiptSaved: @escaping () -> Void,
        makeSplitViewModel: @escaping ([Person]) -> SplitMatrixViewModel
    ) {
        self.ledgerViewModel = ledgerViewModel
        self.onReceiptSaved = onReceiptSaved
        self.makeSplitViewModel = makeSplitViewModel
        _selectedIds = State(initialValue: [ledgerViewModel.selfPerson.id])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("谁参与这单？")
                        .font(.largeTitle.weight(.bold))
                    Text("选中的人参与本单，下一步可以逐项调整")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.muted)
                }

                peopleSection.moduleCard()
            }
            .padding(Space.lg)
        }
        .actionBar { continueButton }
        .glassTabBarClearance()
        .appScreenBackground()
        .navigationTitle("选择参与人")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: selectedIds)
        .sheet(isPresented: $showAddPerson) {
            AddPersonSheet { name, themeColorHex in
                guard let person = ledgerViewModel.addPerson(name: name, themeColorHex: themeColorHex) else {
                    return false
                }
                selectedIds.insert(person.id)
                return true
            }
        }
        .navigationDestination(isPresented: $showSplit) {
            SplitMatrixView(
                viewModel: makeSplitViewModel(selectedPeople),
                ledgerViewModel: ledgerViewModel,
                onReceiptSaved: onReceiptSaved
            )
        }
    }

    private var peopleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("成员")
                    .font(.title3.weight(.bold))
                Spacer()
                Button(action: toggleSelectAll) {
                    Text(allSelected ? "仅自己" : "全选")
                        .font(.fieldLabel)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(AppTheme.primary)
                .buttonStyle(.plain)

                Button {
                    showAddPerson = true
                } label: {
                    AddButtonLabel()
                        .font(.headline.weight(.semibold))
                        .background(AppTheme.surface)
                        .foregroundStyle(AppTheme.primary)
                        .clipShape(Circle())
                        .overlay {
                            Circle().stroke(AppTheme.line, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加成员")
            }

            ForEach(allPeople) { person in
                if person.id != allPeople.first?.id { RowRule() }
                personRow(person)
            }
        }
    }

    private func personRow(_ person: Person) -> some View {
        let isSelected = selectedIds.contains(person.id)
        let color = AppTheme.paletteColor(person.themeColorHex)

        return Button {
            toggle(person)
        } label: {
            HStack(spacing: Space.md) {
                Circle()
                    .fill(isSelected ? color : AppTheme.surfaceTint)
                    .frame(width: 42, height: 42)
                    .overlay {
                        Text(String(person.name.prefix(1)))
                            .font(.headline.weight(.bold))
                            .lineLimit(1).minimumScaleFactor(0.35)
                            .frame(width: 30, height: 32)
                            .accessibilityHidden(true)
                            .foregroundStyle(isSelected ? AppTheme.onAccent : AppTheme.muted)
                    }
                    .overlay {
                        Circle().stroke(isSelected ? color : AppTheme.line, lineWidth: 1)
                    }

                Text(person.name)
                    .font(.headline)
                    .foregroundStyle(isSelected ? AppTheme.ink : AppTheme.muted)

                Spacer()

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isSelected ? color : AppTheme.quiet)
            }
            .padding(.vertical, Space.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "\(person.name)已选择参与分账" : "\(person.name)未参与分账")
    }

    private var continueButton: some View {
        VStack(spacing: 8) {
            Button {
                showSplit = true
            } label: {
                Text("继续分账（\(selectedIds.count)人）")
                    .font(.headline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .contentShape(Rectangle())
            }
            .background(selectedIds.isEmpty ? AppTheme.quiet.opacity(0.35) : AppTheme.primary)
            .foregroundStyle(AppTheme.onAccent)
            .clipShape(Capsule())
            .disabled(selectedIds.isEmpty)

            if selectedIds.isEmpty {
                Text("至少选择一名参与人")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }
        }
    }

    private var allPeople: [Person] {
        [ledgerViewModel.selfPerson] + ledgerViewModel.people
    }

    private var selectedPeople: [Person] {
        allPeople.filter { selectedIds.contains($0.id) }
    }

    private var allSelected: Bool {
        selectedIds.count == allPeople.count
    }

    private func toggle(_ person: Person) {
        if selectedIds.contains(person.id) {
            selectedIds.remove(person.id)
        } else {
            selectedIds.insert(person.id)
        }
    }

    private func toggleSelectAll() {
        if allSelected {
            selectedIds = [ledgerViewModel.selfPerson.id]
        } else {
            selectedIds = Set(allPeople.map(\.id))
        }
    }
}
