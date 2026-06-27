import SwiftUI
import ReceiptSplitterCore
import UniformTypeIdentifiers

struct SettingsView: View {
    @State var viewModel: SettingsViewModel
    let ledgerViewModel: LedgerViewModel?
    @State private var saveFeedback: SaveFeedback?
    @State private var saveFeedbackDismissTask: Task<Void, Never>?
    @State private var saveSuccessCount = 0
    @State private var editingPerson: Person?
    @State private var showAddPerson = false
    @State private var exportedBackupFile: LedgerBackupFile?
    @State private var pendingImportSnapshot: LedgerSnapshot?
    @State private var showBackupImporter = false
    @State private var backupErrorMessage: String?
    @State private var backupFeedback: String?
    @State private var budgetTexts: [String: String] = [:]
    @FocusState private var apiKeyFieldFocused: Bool
    @ScaledMetric(relativeTo: .body) private var currencyPickerWidth: CGFloat = 150

    private struct SaveFeedback: Equatable {
        let text: String
        let isSuccess: Bool
    }

    init(viewModel: SettingsViewModel = SettingsViewModel(), ledgerViewModel: LedgerViewModel? = nil) {
        _viewModel = State(initialValue: viewModel)
        self.ledgerViewModel = ledgerViewModel
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("设置")
                            .font(.largeTitle.weight(.bold))
                        Text("解析服务、偏好和成员管理")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.muted)
                    }

                    apiSection
                    preferencesSection
                    budgetSection
                    membersSection
                    dataBackupSection
                    aboutFooter
                }
                .padding(24)
            }
            .appScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { syncBudgetTexts() }
            .sensoryFeedback(.success, trigger: saveSuccessCount)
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
                Text("导入会用备份内容覆盖当前全部账本数据，且无法撤销。")
            }
            .alert("操作失败", isPresented: backupErrorBinding) {
                Button("好", role: .cancel) { backupErrorMessage = nil }
            } message: {
                Text(backupErrorMessage ?? "请稍后再试")
            }
        }
    }

    // MARK: - DeepSeek

    private var apiSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                sectionIcon("sparkles")
                Text("DeepSeek 解析")
                    .font(.title3.weight(.bold))
                Spacer()
                apiKeyStatusChip
            }

            Text("API Key 只保存在本机 Keychain，用于把小票照片整理成结构化账单。")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            SecureField("粘贴 API Key（sk- 开头）", text: $viewModel.apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.subheadline.monospaced())
                .focused($apiKeyFieldFocused)
                .padding(14)
                .background(AppTheme.surfaceTint)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(apiKeyFieldFocused ? AppTheme.primary.opacity(0.6) : AppTheme.line, lineWidth: 1)
                }

            HStack(spacing: 10) {
                Button {
                    saveAPIKey()
                } label: {
                    Label("保存", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(AppTheme.primary)
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    apiKeyFieldFocused = false
                    Task { await viewModel.testConnection() }
                } label: {
                    HStack(spacing: 7) {
                        if viewModel.connectionTestState == .testing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(AppTheme.primary)
                            Text("测试中…")
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                            Text("测试连接")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(AppTheme.chipTint)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.connectionTestState == .testing)
            }

            feedbackRows
        }
        .appCard(cornerRadius: 24, padding: 20)
    }

    private var apiKeyStatusChip: some View {
        let isConfigured = !viewModel.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Text(isConfigured ? "已配置" : "未配置")
            .font(.caption.weight(.semibold))
            .foregroundStyle(isConfigured ? AppTheme.primary : AppTheme.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isConfigured ? AppTheme.chipTint : AppTheme.surfaceTint)
            .clipShape(Capsule())
    }

    @ViewBuilder
    private var feedbackRows: some View {
        if let saveFeedback {
            Label(saveFeedback.text, systemImage: saveFeedback.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(saveFeedback.isSuccess ? AppTheme.primary : AppTheme.negative)
                .transition(.opacity)
        }

        switch viewModel.connectionTestState {
        case .idle, .testing:
            EmptyView()
        case let .success(latencySeconds):
            Label(String(format: "连接正常，往返 %.1f 秒", latencySeconds), systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.primary)
        case let .failure(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(AppTheme.negative)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveAPIKey() {
        apiKeyFieldFocused = false
        let feedback: SaveFeedback
        do {
            try viewModel.saveAPIKey()
            feedback = SaveFeedback(text: "已保存到本机 Keychain", isSuccess: true)
            saveSuccessCount += 1
        } catch {
            feedback = SaveFeedback(text: "保存失败，请重试", isSuccess: false)
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            saveFeedback = feedback
        }
        saveFeedbackDismissTask?.cancel()
        saveFeedbackDismissTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                saveFeedback = nil
            }
        }
    }

    // MARK: - 偏好

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                sectionIcon("slider.horizontal.3")
                Text("偏好")
                    .font(.title3.weight(.bold))
            }

            VStack(spacing: 0) {
                HStack {
                    Text("默认货币")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Picker("默认货币", selection: Binding(
                        get: { viewModel.defaultCurrency },
                        set: { viewModel.updateDefaultCurrency($0) }
                    )) {
                        ForEach(Currency.allCases, id: \.self) { currency in
                            Text(currency.rawValue).tag(currency)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: currencyPickerWidth)
                }
                .padding(.vertical, 12)

                if let ledgerViewModel {
                    Divider()
                        .overlay(AppTheme.lineSoft)
                    HStack {
                        Text("默认付款人")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Picker("默认付款人", selection: Binding(
                            get: { resolvedDefaultPayerId(ledgerViewModel: ledgerViewModel) },
                            set: { viewModel.updateDefaultPayer($0) }
                        )) {
                            ForEach([ledgerViewModel.selfPerson] + ledgerViewModel.people) { person in
                                Text(person.name).tag(person.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(AppTheme.primary)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .appCard(cornerRadius: 24, padding: 20)
    }

    // MARK: - 成员

    @ViewBuilder
    private var membersSection: some View {
        if let ledgerViewModel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    sectionIcon("person.2")
                    Text("成员")
                        .font(.title3.weight(.bold))
                    Spacer()
                    Button {
                        showAddPerson = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 32, height: 32)
                            .background(AppTheme.chipTint)
                            .foregroundStyle(AppTheme.primary)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加成员")
                }

                if ledgerViewModel.people.isEmpty {
                    Text("还没有成员，点右上角 + 添加；分账时也可以随时添加")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.muted)
                } else {
                    Text("点按成员可修改名字和主题色")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.muted)

                    VStack(spacing: 0) {
                        ForEach(Array(ledgerViewModel.people.enumerated()), id: \.element.id) { index, person in
                            Button {
                                editingPerson = person
                            } label: {
                                HStack(spacing: 12) {
                                    Circle()
                                        .fill(Color(hex: person.themeColorHex))
                                        .frame(width: 34, height: 34)
                                        .overlay {
                                            Text(String(person.name.prefix(1)))
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    Text(person.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.ink)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(AppTheme.quiet)
                                }
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if index < ledgerViewModel.people.count - 1 {
                                Divider()
                                    .overlay(AppTheme.lineSoft)
                            }
                        }
                    }
                }
            }
            .appCard(cornerRadius: 24, padding: 20)
        }
    }

    // MARK: - 月度预算

    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                sectionIcon("target")
                Text("月度预算")
                    .font(.title3.weight(.bold))
            }

            Text("为每种货币设置每月花费目标，统计页「月」视图会显示进度。留空表示不限。")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(Array(Currency.allCases.enumerated()), id: \.element) { index, currency in
                    HStack {
                        Text(currency.rawValue)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        TextField("不限", text: Binding(
                            get: { budgetTexts[currency.rawValue] ?? "" },
                            set: { newValue in
                                budgetTexts[currency.rawValue] = newValue
                                commitBudget(newValue, for: currency)
                            }
                        ))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 120)
                    }
                    .padding(.vertical, 12)

                    if index < Currency.allCases.count - 1 {
                        Divider().overlay(AppTheme.lineSoft)
                    }
                }
            }
        }
        .appCard(cornerRadius: 24, padding: 20)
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
        if ledgerViewModel != nil {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    sectionIcon("externaldrive")
                    Text("数据备份")
                        .font(.title3.weight(.bold))
                }

                Text("把整本账导出为 JSON 文件，可存到「文件」或隔空投送。没有 iCloud，建议定期手动备份；导入会用备份覆盖当前账本。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button {
                        exportBackup()
                    } label: {
                        Label("导出账本", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(AppTheme.primary)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        backupFeedback = nil
                        showBackupImporter = true
                    } label: {
                        Label("导入账本", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(AppTheme.chipTint)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if let backupFeedback {
                    Label(backupFeedback, systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(AppTheme.primary)
                        .transition(.opacity)
                }
            }
            .appCard(cornerRadius: 24, padding: 20)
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

    private func exportBackup() {
        guard let ledgerViewModel else { return }
        backupFeedback = nil
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LedgerBackups", isDirectory: true)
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
        ledgerViewModel?.replaceLedger(with: snapshot)
        pendingImportSnapshot = nil
        withAnimation(.easeInOut(duration: 0.2)) {
            backupFeedback = "已从备份恢复账本"
        }
        saveSuccessCount += 1
    }

    // MARK: - 关于

    private var aboutFooter: some View {
        VStack(spacing: 6) {
            Text("账本数据仅保存在本机 · 不使用 iCloud")
                .font(.caption)
                .foregroundStyle(AppTheme.muted)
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

    private func sectionIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.primary)
            .frame(width: 30, height: 30)
            .background(AppTheme.chipTint)
            .clipShape(Circle())
    }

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

private struct EditPersonSheet: View {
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
                    TextField("姓名", text: $name)
                        .textInputAutocapitalization(.never)
                }

                Section("主题色") {
                    HStack(spacing: 12) {
                        ForEach(AppTheme.personColorPalette, id: \.self) { colorHex in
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
            }
            .navigationTitle("编辑成员")
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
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
