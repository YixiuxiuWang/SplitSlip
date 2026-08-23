import SwiftUI
import ReceiptSplitterCore
import UIKit

struct ReceiptReviewView: View {
    @State var viewModel: ReceiptReviewViewModel
    let ledgerViewModel: LedgerViewModel
    let source: ReceiptSource
    let existingReceipt: Receipt?
    let existingItems: [ReceiptItem]
    let existingShares: [ItemShare]
    /// Raw OCR layout behind this receipt, if any. When present, a debug toolbar
    /// button lets the user export it to reproduce a misparse off-device.
    let debugOCRLayout: OCRLayout?
    let onReceiptSaved: () -> Void
    @State private var selectedPayerId: UUID
    @State private var showSplit = false
    @State private var ocrDumpFile: OCRDumpFile?
    @ScaledMetric(relativeTo: .headline) private var itemIconSize: CGFloat = 34
    @ScaledMetric(relativeTo: .headline) private var itemAmountFieldWidth: CGFloat = 96
    @ScaledMetric(relativeTo: .headline) private var summaryAmountFieldWidth: CGFloat = 112

    init(
        viewModel: ReceiptReviewViewModel,
        ledgerViewModel: LedgerViewModel,
        source: ReceiptSource,
        existingReceipt: Receipt? = nil,
        existingItems: [ReceiptItem] = [],
        existingShares: [ItemShare] = [],
        debugOCRLayout: OCRLayout? = nil,
        onReceiptSaved: @escaping () -> Void
    ) {
        _viewModel = State(initialValue: viewModel)
        self.ledgerViewModel = ledgerViewModel
        self.source = source
        self.existingReceipt = existingReceipt
        self.existingItems = existingItems
        self.existingShares = existingShares
        self.debugOCRLayout = debugOCRLayout
        self.onReceiptSaved = onReceiptSaved
        _selectedPayerId = State(initialValue: Self.initialPayerId(existingReceipt: existingReceipt, ledgerViewModel: ledgerViewModel))
    }

    private static func initialPayerId(existingReceipt: Receipt?, ledgerViewModel: LedgerViewModel) -> UUID {
        if let payerId = existingReceipt?.payerPersonId {
            return payerId
        }
        let validIds = Set(([ledgerViewModel.selfPerson] + ledgerViewModel.people).map(\.id))
        if let defaultPayerId = UserDefaultsAppSettingsStore().loadDefaultPayerId(), validIds.contains(defaultPayerId) {
            return defaultPayerId
        }
        return ledgerViewModel.selfPerson.id
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(existingReceipt == nil ? "校对" : "编辑账单")
                        .font(.largeTitle.weight(.bold))
                    Text("确认项目、金额、优惠和付款人")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.muted)
                }

                receiptCard
                itemsSection
                unassignedLinesSection
                summarySection
                continueButton
            }
            .padding(24)
            .padding(.bottom, 96)
        }
        .appScreenBackground()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("校对小票")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { dismissKeyboard() }
            }
            if let debugOCRLayout {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        exportOCRDump(debugOCRLayout)
                    } label: {
                        Image(systemName: "doc.text.magnifyingglass")
                    }
                    .accessibilityLabel("导出原始 OCR")
                }
            }
        }
        .sheet(item: $ocrDumpFile) { file in
            ActivityShareSheet(activityItems: [file.url])
        }
        .navigationDestination(isPresented: $showSplit) {
            if existingReceipt == nil {
                ParticipantSelectionView(
                    ledgerViewModel: ledgerViewModel,
                    onReceiptSaved: onReceiptSaved
                ) { participants in
                    SplitMatrixViewModel(
                        parsedReceipt: viewModel.parsedReceipt,
                        payer: selectedPayer,
                        people: people,
                        source: source,
                        defaultParticipants: participants
                    )
                }
            } else {
                SplitMatrixView(
                    viewModel: splitMatrixViewModel(),
                    ledgerViewModel: ledgerViewModel,
                    onReceiptSaved: onReceiptSaved
                )
            }
        }
    }

    private var receiptCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("商家")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
                TextField("商家", text: $viewModel.parsedReceipt.merchantName)
                    .font(.title3.weight(.bold))
                    .textInputAutocapitalization(.words)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("日期")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
                TextField("YYYY-MM-DD", text: $viewModel.parsedReceipt.dateISO8601)
                    .font(.headline)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("付款人")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
                Picker("付款人", selection: $selectedPayerId) {
                    ForEach(people) { person in
                        Text(person.name).tag(person.id)
                    }
                }
                .pickerStyle(.menu)
                .tint(AppTheme.primary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("分类")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
                Picker("分类", selection: Binding(
                    get: { viewModel.parsedReceipt.category ?? .other },
                    set: { viewModel.parsedReceipt.category = $0 }
                )) {
                    ForEach(ReceiptCategory.allCases, id: \.self) { category in
                        Label(category.displayName, systemImage: category.symbolName).tag(category)
                    }
                }
                .pickerStyle(.menu)
                .tint(AppTheme.primary)
            }

            Divider()
                .overlay(AppTheme.line)

            HStack {
                Text("结构化结果")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(AppTheme.chipTint)
                    .clipShape(Capsule())
                Spacer()
                Text(Money(minorUnits: viewModel.parsedReceipt.totalMinor, currency: viewModel.parsedReceipt.currency).displayString)
                    .font(.headline.weight(.bold))
                    .monospacedDigit()
            }

            if let message = viewModel.validationMessage {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.negative)
                    if let detail = viewModel.validationDetailMessage {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(AppTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let hint = viewModel.reconciliationHint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(AppTheme.negative)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .appCard(cornerRadius: 24, padding: 22)
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("汇总")
                .font(.title3.weight(.bold))
            ForEach(ReceiptReviewViewModel.summaryFieldsInDisplayOrder, id: \.self) { field in
                editableAmountRow(field: field)
            }
        }
    }

    @ViewBuilder
    private var unassignedLinesSection: some View {
        if !viewModel.parsedReceipt.unassignedAmountLines.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("未归类金额行")
                    .font(.title3.weight(.bold))
                Text("这些 OCR 行包含金额但未被识别为项目，可以转为项目或忽略")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)

                ForEach(Array(viewModel.parsedReceipt.unassignedAmountLines.enumerated()), id: \.offset) { index, line in
                    unassignedLineRow(index: index, line: line)
                }
            }
        }
    }

    private func unassignedLineRow(index: Int, line: String) -> some View {
        HStack(spacing: 12) {
            Text(line)
                .font(.subheadline)
                .foregroundStyle(AppTheme.ink)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("转为项目") {
                viewModel.convertUnassignedLineToItem(at: index)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppTheme.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(AppTheme.chipTint)
            .clipShape(Capsule())
            .buttonStyle(.plain)

            Button {
                viewModel.ignoreUnassignedLine(at: index)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
                    .background(AppTheme.surfaceTint)
                    .foregroundStyle(AppTheme.muted)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("忽略该行")
        }
        .appCard(cornerRadius: 18, padding: 16)
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("项目")
                    .font(.title3.weight(.bold))
                Spacer()
                Button {
                    viewModel.addItem()
                } label: {
                    Image(systemName: "plus")
                        .font(.headline.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .background(AppTheme.surface)
                        .foregroundStyle(AppTheme.primary)
                        .clipShape(Circle())
                        .overlay {
                            Circle().stroke(AppTheme.line, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("添加项目")
            }

            ForEach(Array(viewModel.itemRowIdentifiers.enumerated()), id: \.element) { index, _ in
                editableItemRow(index: index)
            }
        }
    }

    private func editableItemRow(index: Int) -> some View {
        let suspect = viewModel.isItemAmountSuspect(at: index)
        return HStack(spacing: 12) {
            Text(viewModel.itemIcon(at: index))
                .font(.title3)
                .frame(width: itemIconSize, height: itemIconSize)
                .background(AppTheme.surfaceTint)
                .clipShape(Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                TextField("项目名", text: Binding(
                    get: { viewModel.itemName(at: index) },
                    set: { viewModel.updateItemName(at: index, text: $0) }
                ))
                .font(.headline)

                Text(viewModel.itemSourceLine(at: index))
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
                    .lineLimit(1)
            }
            if suspect {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(AppTheme.negative)
                    .accessibilityLabel("金额可能漏识，请核对")
            }
            TextField("0.00", text: Binding(
                get: { viewModel.amountText(for: viewModel.itemAmountMinor(at: index)) },
                set: { viewModel.updateItemAmount(at: index, text: $0) }
            ))
            .font(.headline.weight(.semibold))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .foregroundStyle(suspect ? AppTheme.negative : AppTheme.ink)
            .frame(width: itemAmountFieldWidth)

            Button {
                viewModel.removeItem(at: index)
            } label: {
                Image(systemName: "minus")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
                    .background(AppTheme.surfaceTint)
                    .foregroundStyle(AppTheme.negative)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除项目")
        }
        .appCard(cornerRadius: 18, padding: 16)
    }

    private func editableAmountRow(field: ReceiptReviewViewModel.SummaryField) -> some View {
        editableAmountRow(title: field.title, amountText: Binding(
            get: { viewModel.amountText(for: field) },
            set: { viewModel.updateSummaryAmount(field, text: $0) }
        ), emphasized: field.isEmphasized)
    }

    private func editableAmountRow(title: String, amountText: Binding<String>, emphasized: Bool = false) -> some View {
        HStack {
            Text(title)
                .font(emphasized ? .headline.weight(.bold) : .headline)
            Spacer()
            TextField("0.00", text: amountText)
                .font(.headline.weight(.semibold))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: summaryAmountFieldWidth)
        }
        .appCard(cornerRadius: 18, padding: 16)
    }

    private var continueButton: some View {
        Button("继续分账") {
            showSplit = true
        }
            .font(.headline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(viewModel.isValid ? AppTheme.primary : AppTheme.quiet.opacity(0.35))
            .foregroundStyle(.white)
            .clipShape(Capsule())
            .disabled(!viewModel.isValid)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func exportOCRDump(_ layout: OCRLayout) {
        guard let url = try? OCRLayoutDebugDump.writeFile(
            for: layout,
            merchant: viewModel.parsedReceipt.merchantName
        ) else { return }
        ocrDumpFile = OCRDumpFile(url: url)
    }

    private var people: [Person] {
        [ledgerViewModel.selfPerson] + ledgerViewModel.people
    }

    private var selectedPayer: Person {
        people.first { $0.id == selectedPayerId } ?? ledgerViewModel.selfPerson
    }

    private func splitMatrixViewModel() -> SplitMatrixViewModel {
        if let existingReceipt {
            return SplitMatrixViewModel(
                parsedReceipt: viewModel.parsedReceipt,
                payer: selectedPayer,
                people: people,
                source: source,
                existingReceipt: existingReceipt,
                existingItems: existingItems,
                existingShares: existingShares
            )
        }

        return SplitMatrixViewModel(
            parsedReceipt: viewModel.parsedReceipt,
            payer: selectedPayer,
            people: people,
            source: source
        )
    }
}

private struct OCRDumpFile: Identifiable {
    let id = UUID()
    let url: URL
}
