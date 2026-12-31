import SwiftUI
import ReceiptSplitterCore
import UniformTypeIdentifiers

struct SettingsView: View {
    @State var viewModel: SettingsViewModel
    let ledgerViewModel: LedgerViewModel?
    @State private var saveSuccessCount = 0
    @State private var editingPerson: Person?
    @State private var showAddPerson = false
    @State private var exportedBackupFile: LedgerBackupFile?
    @State private var pendingImportSnapshot: LedgerSnapshot?
    @State private var showBackupImporter = false
    @State private var backupErrorMessage: String?
    @State private var backupFeedback: String?
    @State private var budgetTexts: [String: String] = [:]
    @State private var showPantryProfiles = false
    @State private var showRecurringBills = false

    init(viewModel: SettingsViewModel = SettingsViewModel(), ledgerViewModel: LedgerViewModel? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.ledgerViewModel = ledgerViewModel
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HeroPanel(floatingCard: true) {
                        HeroPanelTitle(title: "设置", subtitle: "小鱼记账 · 偏好与成员管理")
                        groupTitle(ledgerViewModel == nil ? "偏好" : "账本数据", onWater: true)
                            .padding(.top, Space.md)
                            .padding(.bottom, Space.sm)
                    }
                    VStack(alignment: .leading, spacing: Space.lg) {
                        dataBackupSection
                        preferencesSection
                        budgetSection
                        membersSection
                        toolsSection
                        aboutFooter
                    }
                    .padding(.horizontal, Space.lg)
                }
                .padding(.bottom, Space.xxl)
            }
            .oceanScreen()
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { syncBudgetTexts() }
            .sensoryFeedback(.success, trigger: saveSuccessCount)
            .sheet(isPresented: $showPantryProfiles) {
                if let ledgerViewModel {
                    PantryProfileView(ledgerViewModel: ledgerViewModel)
                }
            }
            .sheet(isPresented: $showRecurringBills) {
                if let ledgerViewModel {
                    RecurringBillsView(ledgerViewModel: ledgerViewModel)
                }
            }
            .sheet(item: $editingPerson) { person in
                EditPersonSheet(
                    person: person,
                    canDelete: ledgerViewModel?.canDeletePerson(id: person.id) ?? false,
                    onSave: { name, themeColorHex in
                        ledgerViewModel?.updatePerson(id: person.id, name: name, themeColorHex: themeColorHex) ?? false
                    },
                    onDelete: {
                        ledgerViewModel?.deletePerson(id: person.id) ?? false
                    }
                )
            }
            .sheet(isPresented: $showAddPerson) {
                AddPersonSheet { name, themeColorHex in
                    ledgerViewModel?.addPerson(name: name, themeColorHex: themeColorHex) != nil
                }
            }
            .sheet(item: $exportedBackupFile) { file in
                ActivityShareSheet(activityItems: [file.url])
            }
            .fileImporter(isPresented: $showBackupImporter, allowedContentTypes: [.json]) { result in
                handleImportResult(result)
            }
            .alert("覆盖导入账本", isPresented: importConfirmBinding) {
                Button("覆盖导入", role: .destructive) { confirmImport() }
                Button("取消", role: .cancel) { pendingImportSnapshot = nil }
            } message: {
                Text("这里只用于恢复小鱼自己的备份。旧 App 请用「从旧 App 搬过来」。导入会覆盖当前账本，无法撤销。")
            }
            .alert("操作失败", isPresented: backupErrorBinding) {
                Button("好", role: .cancel) { backupErrorMessage = nil }
            } message: {
                Text(backupErrorMessage ?? "请稍后再试")
            }
        }
    }

    // MARK: - 偏好

    private func groupTitle(_ title: String, onWater: Bool = false) -> some View {
        Text(title).font(.footnote.weight(.semibold))
            .foregroundStyle(onWater ? AppTheme.onHeroMuted : AppTheme.muted)
            .padding(.leading, Space.sm)
            .accessibilityAddTraits(.isHeader)
    }

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if ledgerViewModel != nil { groupTitle("偏好") }
            VStack(spacing: 0) {
                // 无障碍字号下换轴：USD/RMB 两段的段宽是 @ScaledMetric，AX5 下整个
                // 胶囊要 350pt 开外，和标签并排就顶穿了卡片——而且撑破的是整页宽度，
                // 标题和别的卡片会跟着一起被裁。
                AdaptiveHStack(alignment: .center) {
                    Text("默认货币")
                        .font(.rowTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    CurrencySegmentedControl(selection: Binding(
                        get: { viewModel.defaultCurrency },
                        set: { viewModel.updateDefaultCurrency($0) }
                    ))
                    .accessibilityLabel("默认货币")
                }
                .padding(.vertical, Space.md)

                if let ledgerViewModel {
                    RowRule(iconSize: 0)
                    AdaptiveHStack(alignment: .center) {
                        Text("默认付款人")
                            .font(.rowTitle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        let people = [ledgerViewModel.selfPerson] + ledgerViewModel.people
                        let current = resolvedDefaultPayerId(ledgerViewModel: ledgerViewModel)
                        let name = people.first(where: { $0.id == current })?.name ?? ledgerViewModel.selfPerson.name
                        Menu {
                            Picker("默认付款人", selection: Binding(
                                get: { current },
                                set: { viewModel.updateDefaultPayer($0) }
                            )) {
                                ForEach(people) { person in
                                    Text(person.name).tag(person.id)
                                }
                            }
                        } label: {
                            HStack(spacing: Space.xs) {
                                Text(name)
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                                    .accessibilityHidden(true)
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("默认付款人")
                            .accessibilityValue(name)
                        }
                        .tint(AppTheme.primary)
                    }
                    .padding(.vertical, 6)
                }
            }
            .moduleCard(vertical: Space.sm)
        }
    }

    @ViewBuilder
    private var toolsSection: some View {
        if let ledgerViewModel {
            let gapCount = ledgerViewModel.pantryProfileGaps.count
            let pendingCount = ledgerViewModel.pendingRecurringAmountEntries.count
            VStack(alignment: .leading, spacing: Space.sm) {
                groupTitle("记账工具")
                VStack(alignment: .leading, spacing: 0) {
                    Button { showPantryProfiles = true } label: {
                        LedgerDataRow("商品档案", (gapCount > 0 ? "还有 \(gapCount) 个商品没填" : "都填齐了")
                                      + " · 已填 \(ledgerViewModel.pantryProfiles.count) 条", "scalemass")
                    }
                    toolHint("填一次重量和营养，以后自动算", "填一次重量和营养，以后每次买同一样东西都自动算。按花钱多少排序，从上往下填。")
                    RowRule(iconSize: Space.xxl)
                    Button { showRecurringBills = true } label: {
                        LedgerDataRow("定期账单", (ledgerViewModel.recurringBills.isEmpty ? "还没有定期账单" : "已设 \(ledgerViewModel.recurringBills.count) 条")
                                      + " · " + (pendingCount > 0 ? "\(pendingCount) 笔待填金额" : "到期自动入账"), "calendar")
                    }
                    toolHint("固定金额自动入账，浮动金额手填", "房租、水电、订阅每月不用重录。固定金额到期直接入账，浮动金额等你填。")
                }
                .buttonStyle(.plain)
                .moduleCard(vertical: Space.xs)
            }
        }
    }

    private func toolHint(_ text: String, _ detail: String) -> some View {
        Text(text).font(.supporting).foregroundStyle(AppTheme.muted)
            .accessibilityLabel(detail)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, Space.xxl + Space.md)
            .padding(.bottom, Space.md)
    }

    // MARK: - 成员

    @ViewBuilder
    private var membersSection: some View {
        if let ledgerViewModel {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    groupTitle("成员")
                    Spacer()
                    Button {
                        showAddPerson = true
                    } label: {
                        AddButtonLabel()
                            .font(.rowTitle)
                            .background(AppTheme.chipTint)
                            .foregroundStyle(AppTheme.primary)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加成员")
                }

                VStack(alignment: .leading, spacing: Space.sm) {
                    if ledgerViewModel.people.isEmpty {
                        EmptyStateView(
                            icon: "person.badge.plus",
                            title: "还没有成员，点右上角 + 添加；分账时也可以随时添加",
                            tint: AppTheme.paletteColor(AppTheme.miaHex)
                        )
                    } else {
                        Text("点按成员可修改名字和主题色")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.muted)

                        VStack(spacing: 0) {
                            ForEach(Array(ledgerViewModel.people.enumerated()), id: \.element.id) { index, person in
                                Button {
                                    editingPerson = person
                                } label: {
                                    HStack(spacing: Space.md) {
                                        Circle()
                                            .fill(AppTheme.paletteColor(person.themeColorHex))
                                            .frame(width: 34, height: 34)
                                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                                            .overlay {
                                                Text(String(person.name.prefix(1)))
                                                    .font(.subheadline.weight(.bold))
                                                    .foregroundStyle(AppTheme.onAccent)
                                            }
                                        Text(person.name)
                                            .font(.rowTitle)
                                            .foregroundStyle(AppTheme.ink)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(AppTheme.quiet)
                                    }
                                    .padding(.vertical, Space.md)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if index < ledgerViewModel.people.count - 1 {
                                    RowRule(iconSize: 34)
                                }
                            }
                        }
                    }
                }
                .moduleCard(light: ledgerViewModel.people.isEmpty)
            }
        }
    }

    // MARK: - 月度预算

    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            groupTitle("月度预算")
            VStack(alignment: .leading, spacing: Space.sm) {
                Text("为每种货币设置每月花费目标，统计页「月」视图会显示进度。留空表示不限。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    ForEach(Array(Currency.allCases.enumerated()), id: \.element) { index, currency in
                        // 输入框给宽度上限而不是定值，换行交给 AdaptiveHStack——和校对页
                        // 的汇总行同一套写法。
                        AdaptiveHStack(alignment: .center) {
                            Text(currency.rawValue)
                                .font(.rowTitle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            TextField("不限", text: Binding(
                                get: { budgetTexts[currency.rawValue] ?? "" },
                                set: { newValue in
                                    budgetTexts[currency.rawValue] = newValue
                                    commitBudget(newValue, for: currency)
                                }
                            ), prompt: Text("不限").foregroundColor(AppTheme.quiet))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(maxWidth: 120, alignment: .trailing)
                        }
                        .padding(.vertical, Space.md)

                        if index < Currency.allCases.count - 1 {
                            RowRule(iconSize: 0)
                        }
                    }
                }
            }
            .moduleCard()
        }
    }

    private func syncBudgetTexts() {
        for currency in Currency.allCases where budgetTexts[currency.rawValue] == nil {
            if let minor = viewModel.monthlyBudgetMinor(for: currency) {
                budgetTexts[currency.rawValue] = String(format: "%.2f", Double(minor) / 100)
            } else {
                budgetTexts[currency.rawValue] = ""
            }
        }
    }

    private func commitBudget(_ text: String, for currency: Currency) {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        if trimmed.isEmpty {
            viewModel.updateMonthlyBudget(nil, for: currency)
        } else if let value = Double(trimmed), value >= 0 {
            viewModel.updateMonthlyBudget(Int((value * 100).rounded()), for: currency)
        }
    }

    // MARK: - 数据备份

    @ViewBuilder
    private var dataBackupSection: some View {
        if let ledger = ledgerViewModel {
            VStack(alignment: .leading, spacing: 0) {
                NavigationLink { FishSyncView(ledger: ledger) } label: {
                    LedgerDataRow("跟鱼同步", "配对设备，查看同步进度", "arrow.triangle.2.circlepath")
                }
                RowRule(iconSize: Space.xxl)
                NavigationLink { MoveFlow(ledger: ledger, settings: viewModel).migrationPage() } label: {
                    LedgerDataRow("从旧 App 搬过来", "先核对余额，再搬入旧账", "shippingbox")
                }
                RowRule(iconSize: Space.xxl)
                HistoryLink(ledger: ledger, placement: .settings)
                RowRule(iconSize: Space.xxl)
                Button { exportBackup() } label: {
                    LedgerDataRow("导出账本", "保存一份当前账本的备份", "square.and.arrow.up")
                }
                RowRule(iconSize: Space.xxl)
                Button {
                    backupFeedback = nil
                    showBackupImporter = true
                } label: {
                    LedgerDataRow("覆盖导入", "用备份替换当前账本，请先核对文件", "square.and.arrow.down")
                }
                if let backupFeedback {
                    Label(backupFeedback, systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(AppTheme.primary)
                }
            }
            .buttonStyle(.plain)
            .moduleCard(vertical: Space.xs)
        }
    }

    private var importConfirmBinding: Binding<Bool> {
        Binding(
            get: { pendingImportSnapshot != nil },
            set: { isPresented in
                if !isPresented {
                    pendingImportSnapshot = nil
                }
            }
        )
    }

    private var backupErrorBinding: Binding<Bool> {
        Binding(
            get: { backupErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    backupErrorMessage = nil
                }
            }
        )
    }

    #if DEBUG && targetEnvironment(simulator)
    static func exportDirectory(for fixture: FishUIFixture?) -> URL {
        let root = fixture == nil ? URL.temporaryDirectory : FishUIFixture.directory
        return root.appending(path: "LedgerBackups", directoryHint: .isDirectory)
    }
    #endif

    private func exportBackup() {
        guard let ledgerViewModel else { return }
        backupFeedback = nil
        do {
            #if DEBUG && targetEnvironment(simulator)
            let directory = Self.exportDirectory(for: FishUIFixture.current)
            #else
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LedgerBackups", isDirectory: true)
            #endif
            let url = try LedgerBackup.writeBackup(snapshot: ledgerViewModel.currentSnapshot, to: directory)
            exportedBackupFile = LedgerBackupFile(url: url)
        } catch {
            backupErrorMessage = "无法生成备份文件，请稍后再试"
        }
    }

    private func handleImportResult(_ result: Result<URL, Error>) {
        switch result {
        case let .success(url):
            let needsStop = url.startAccessingSecurityScopedResource()
            defer { if needsStop { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                pendingImportSnapshot = try LedgerBackup.decodeSnapshot(from: data)
            } catch let error as LedgerBackupError {
                backupErrorMessage = error.errorDescription
            } catch {
                backupErrorMessage = "无法读取该备份文件，请确认文件未损坏"
            }
        case .failure:
            backupErrorMessage = "未能打开所选文件"
        }
    }

    private func confirmImport() {
        guard let snapshot = pendingImportSnapshot else { return }
        var saved = false
        ledgerViewModel?.replaceLedger(with: snapshot) { saved = true }
        guard saved else {
            backupFeedback = nil
            backupErrorMessage = "未能确认账本有变更，请重新打开账本核对。"
            return
        }
        pendingImportSnapshot = nil
        backupFeedback = "已从备份恢复账本"
        saveSuccessCount += 1
    }

    // MARK: - 关于

    private var aboutFooter: some View {
        VStack(spacing: 6) {
            Text("版本 \(Self.appVersionText)")
                .font(.caption2)
                .foregroundStyle(AppTheme.quiet)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    private static let appVersionText: String = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        if let build, !build.isEmpty {
            return "\(version) (\(build))"
        }
        return version
    }()

    private func resolvedDefaultPayerId(ledgerViewModel: LedgerViewModel) -> UUID {
        let validIds = Set(([ledgerViewModel.selfPerson] + ledgerViewModel.people).map(\.id))
        if let payerId = viewModel.defaultPayerId, validIds.contains(payerId) {
            return payerId
        }
        return ledgerViewModel.selfPerson.id
    }
}

private struct LedgerBackupFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct EditPersonSheet: View {
    @Environment(\.dismiss) private var dismiss
    let person: Person
    let canDelete: Bool
    let onSave: (String, String) -> Bool
    let onDelete: () -> Bool

    @State private var name: String
    @State private var selectedColorHex: String
    @State private var showDeleteConfirm = false

    init(
        person: Person,
        canDelete: Bool,
        onSave: @escaping (String, String) -> Bool,
        onDelete: @escaping () -> Bool
    ) {
        self.person = person
        self.canDelete = canDelete
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: person.name)
        _selectedColorHex = State(initialValue: person.themeColorHex)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("姓名", text: $name, prompt: Text("姓名").foregroundColor(AppTheme.muted))
                        .textInputAutocapitalization(.never)
                }
                .listRowBackground(AppTheme.surface)

                Section("主题色") {
                    MemberColorPicker(selectedColorHex: $selectedColorHex)
                }
                .listRowBackground(AppTheme.lightSurface)

                Section {
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Text("删除成员")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!canDelete)
                } footer: {
                    if !canDelete {
                        Text("该成员已有账单或结清记录，无法删除")
                    }
                }
                .listRowBackground(AppTheme.surface)
            }
            .navigationTitle("编辑成员")
            .navigationBarTitleDisplayMode(.inline)
            .moduleForm()
            .tint(AppTheme.primary)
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
            .confirmationDialog("删除成员？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if onDelete() { dismiss() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("仅删除这个成员本身，不影响任何账单。")
            }
        }
    }
}

struct LedgerDataRow: View {
    let title: String
    let subtitle: String?
    let icon: String

    init(_ title: String, _ subtitle: String?, _ icon: String) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: Space.md) {
            ModuleIcon(symbol: icon)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(.rowTitle).foregroundStyle(AppTheme.ink)
                if let subtitle {
                    Text(subtitle).font(.supporting).foregroundStyle(AppTheme.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.right").font(.caption.bold())
                .foregroundStyle(AppTheme.muted).accessibilityHidden(true)
        }
        .padding(.vertical, Space.md)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}
