import SwiftUI
import ReceiptSplitterCore

private let unchangedBillNotice = "没有改动，无需保存。"

/// 定期账单模板的增删改查。放在设置里：这是「填一次、之后自动入账」的配置，
/// 不是日常翻账。账本页只该看已经落地的记录。
struct RecurringBillsView: View {
    @Environment(\.dismiss) private var dismiss
    let ledgerViewModel: LedgerViewModel

    @State private var editingBill: RecurringBill?
    @State private var isCreating = false

    private var bills: [RecurringBill] {
        ledgerViewModel.recurringBills.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    Text("房租、水电、订阅这类每月重复的支出，在这里设一次。固定金额到期直接入账；金额会变的留空，到期再填。")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.muted)
                        .moduleCard(light: true)
                    if bills.isEmpty {
                        EmptyStateView(
                            icon: "calendar.badge.plus",
                            title: "还没有定期账单",
                            tint: AppTheme.paletteColor(AppTheme.warmHex)
                        )
                        .moduleCard(light: true)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(bills.enumerated()), id: \.element.id) { index, bill in
                                Button {
                                    editingBill = bill
                                } label: {
                                    billRow(bill)
                                }
                                .buttonStyle(.plain)

                                if index < bills.count - 1 {
                                    Divider().overlay(AppTheme.lineSoft)
                                }
                            }
                        }
                        .moduleCard(vertical: Space.sm)
                    }
                }
                .padding(Space.lg)
            }
            .appScreenBackground()
            .navigationTitle("定期账单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isCreating = true
                    } label: {
                        AddButtonLabel()
                    }
                    .accessibilityLabel("添加定期账单")
                }
            }
            .sheet(item: $editingBill) { bill in
                RecurringBillEditorView(
                    bill: bill,
                    people: [ledgerViewModel.selfPerson] + ledgerViewModel.people,
                    onSave: saveBill,
                    onDelete: {
                        ledgerViewModel.deleteRecurringBill(id: bill.id)
                    }
                )
            }
            .sheet(isPresented: $isCreating) {
                RecurringBillEditorView(
                    bill: nil,
                    defaultPayerId: ledgerViewModel.selfPerson.id,
                    people: [ledgerViewModel.selfPerson] + ledgerViewModel.people,
                    onSave: saveBill,
                    onDelete: nil
                )
            }
        }
    }

    func saveBill(_ bill: RecurringBill) -> String? {
        guard ledgerViewModel.hasPersistentStore,
              ledgerViewModel.upsertRecurringBill(bill, generatingThrough: .now) else {
            if ledgerViewModel.isUnchangedRecurringBill(bill) { return unchangedBillNotice }
            return ledgerViewModel.hasRecurringPayer(bill.payerPersonId)
                ? "未能确认保存结果，请重新打开账本核对。"
                : "原付款人已不在账本中，请重新选择付款人。"
        }
        return nil
    }

    private func billRow(_ bill: RecurringBill) -> some View {
        AdaptiveHStack(spacing: Space.md, alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(bill.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.ink)
                Text(Self.subtitle(for: bill))
                    .font(.caption)
                    .foregroundStyle(AppTheme.muted)
                if !ledgerViewModel.hasRecurringPayer(bill.payerPersonId) {
                    Text("付款人已不在账本中，请点开重选。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.negative)
                }
            }
            Spacer()
            if bill.isPaused {
                Text("已暂停")
                    .font(.fieldLabel)
                    .foregroundStyle(AppTheme.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppTheme.surfaceTint)
                    .clipShape(Capsule())
            }
            Image(systemName: "chevron.right")
                .font(.fieldLabel)
                .foregroundStyle(AppTheme.quiet)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    static func subtitle(for bill: RecurringBill) -> String {
        let amount: String
        if let minor = bill.amountMinor {
            amount = Money(minorUnits: minor, currency: bill.currency).displayString
        } else {
            amount = "金额浮动"
        }
        return "\(amount) · \(bill.schedule.displayName)"
    }
}

extension RecurringSchedule {
    var displayName: String {
        switch self {
        case let .monthly(every, anchorDay):
            if every == 1 {
                return "每月 \(anchorDay) 日"
            }
            return "每 \(every) 个月 \(anchorDay) 日"
        }
    }

    var every: Int {
        switch self {
        case let .monthly(every, _): every
        }
    }

    var anchorDay: Int {
        switch self {
        case let .monthly(_, anchorDay): anchorDay
        }
    }
}

struct RecurringBillEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let people: [Person]
    let onSave: (RecurringBill) -> String?
    let onDelete: (() -> Void)?

    private let existingBill: RecurringBill?
    private let createdAt: Date

    @State private var displayName: String
    @State private var amountText: String
    @State private var currency: Currency
    @State private var payerPersonId: UUID
    @State private var saveIssue: String?
    @State private var category: ReceiptCategory
    @State private var every: Int
    @State private var anchorDay: Int
    @State private var startDate: Date
    @State private var hasEndDate: Bool
    @State private var endDate: Date
    @State private var isPaused: Bool
    @State private var showDeleteConfirm = false

    init(
        bill: RecurringBill?,
        defaultPayerId: UUID? = nil,
        people: [Person],
        onSave: @escaping (RecurringBill) -> String?,
        onDelete: (() -> Void)?
    ) {
        self.people = people
        self.onSave = onSave
        self.onDelete = onDelete
        self.existingBill = bill
        self.createdAt = bill?.createdAt ?? .now
        _displayName = State(initialValue: bill?.displayName ?? "")
        _amountText = State(initialValue: bill.flatMap { $0.amountMinor.map(RecurringBillMaterializer.amountText(minorUnits:)) } ?? "")
        _currency = State(initialValue: bill?.currency ?? .usd)
        _payerPersonId = State(initialValue: bill?.payerPersonId ?? defaultPayerId ?? people.first?.id ?? UUID())
        _category = State(initialValue: bill?.category ?? .other)
        _every = State(initialValue: bill?.schedule.every ?? 1)
        _anchorDay = State(initialValue: bill?.schedule.anchorDay ?? 1)
        _startDate = State(initialValue: bill?.startDate ?? .now)
        _hasEndDate = State(initialValue: bill?.endDate != nil)
        _endDate = State(initialValue: bill?.endDate ?? .now)
        _isPaused = State(initialValue: bill?.isPaused ?? false)
    }

    private var canSave: Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && every >= 1
            && (1...31).contains(anchorDay)
            && amountInputIsAllowed
    }

    /// 空 = 浮动；正数 = 固定。≤ 0 不允许存成固定金额——$0 入账是假账，
    /// 也不该被悄悄改成浮动，否则用户以为设了数、实际每月还要再填。
    private var amountInputIsAllowed: Bool {
        let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        guard let minor = RecurringBillMaterializer.parseAmountMinor(from: amountText) else { return false }
        return minor > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("账单") {
                    TextField("名称", text: $displayName)
                    TextField("金额（留空 = 每月再填）", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("币种", selection: $currency) {
                        ForEach(Currency.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    Picker("付款人", selection: $payerPersonId) {
                        if !people.contains(where: { $0.id == payerPersonId }) {
                            Text("请重新选择付款人").tag(payerPersonId)
                        }
                        ForEach(people) { person in
                            Text(person.name).tag(person.id)
                        }
                    }
                    .onChange(of: payerPersonId) { saveIssue = nil }
                    if saveIssue == unchangedBillNotice {
                        Text(unchangedBillNotice).foregroundStyle(.secondary)
                            .onChange(of: makeBill()) { saveIssue = nil }
                    } else if let saveIssue {
                        Text(saveIssue).foregroundStyle(AppTheme.negative)
                    }
                    Picker("分类", selection: $category) {
                        ForEach(ReceiptCategory.allCases, id: \.self) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                }
                .listRowBackground(AppTheme.surface)

                Section("周期") {
                    Stepper("每 \(every) 个月", value: $every, in: 1...24)
                    Stepper("每月 \(anchorDay) 日", value: $anchorDay, in: 1...31)
                    DatePicker("起始日", selection: $startDate, displayedComponents: .date)
                        .environment(\.locale, AppDateFormat.locale)
                    Toggle("有结束日", isOn: $hasEndDate)
                    if hasEndDate {
                        DatePicker("结束日", selection: $endDate, displayedComponents: .date)
                            .environment(\.locale, AppDateFormat.locale)
                    }
                    Toggle("暂停", isOn: $isPaused)
                }
                .listRowBackground(AppTheme.surface)

                if onDelete != nil {
                    Section {
                        Button("删除定期账单", role: .destructive) {
                            showDeleteConfirm = true
                        }
                    }
                    .listRowBackground(AppTheme.surface)
                }
            }
            .navigationTitle(existingBill == nil ? "添加定期账单" : "编辑定期账单")
            .navigationBarTitleDisplayMode(.inline)
            .moduleForm()
            .tint(AppTheme.primary)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let issue = onSave(makeBill()) {
                            saveIssue = issue
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .confirmationDialog("删除这条定期账单？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    onDelete?()
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("已入账的记录会保留，未填金额的待填条目会一起删掉。")
            }
        }
    }

    private func makeBill() -> RecurringBill {
        let trimmedAmount = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = trimmedAmount.isEmpty ? nil : RecurringBillMaterializer.parseAmountMinor(from: amountText)
        let amountMinor = (parsed ?? 0) > 0 ? parsed : nil
        let name = displayName == existingBill?.displayName
            ? displayName : displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return RecurringBill(
            id: existingBill?.id ?? UUID(),
            displayName: name,
            currency: currency,
            payerPersonId: payerPersonId,
            category: category == .other && existingBill?.category != .other ? nil : category,
            amountMinor: amountMinor,
            schedule: .monthly(every: every, anchorDay: anchorDay),
            startDate: startDate,
            endDate: hasEndDate ? endDate : nil,
            isPaused: isPaused,
            lastGeneratedOccurrence: existingBill?.lastGeneratedOccurrence,
            note: existingBill?.note,
            createdAt: createdAt
        )
    }
}
