import PhotosUI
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
    @State private var showPantryProfiles = false
    @State private var showRecurringBills = false
    @State private var fishPairCode = ""
    @State private var fishFeedback = ""
    @State private var fishHost = (try? FishPairing(FishPairing.store.loadAPIKey() ?? "").base.host) ?? ""
#if DEBUG
    @State private var visionComparisonPhoto: PhotosPickerItem?
#endif
    @FocusState private var apiKeyFieldFocused: Bool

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
                    // 英雄面板自带水平内缩，抵掉外层的 24pt。
                    HeroPanel {
                        HeroPanelTitle(title: "设置", subtitle: "解析服务、偏好和成员管理")
                    }
                    .padding(.horizontal, -24)
                    .cardEntrance(0)

                    apiSection.cardEntrance(1)
                    fishSection
#if DEBUG
                    visionDiagnosticSection.cardEntrance(2)
#endif
                    preferencesSection.cardEntrance(2)
                    budgetSection.cardEntrance(3)
                    membersSection.cardEntrance(4)
                    pantrySection.cardEntrance(5)
                    recurringBillsSection.cardEntrance(6)
                    dataBackupSection
                    aboutFooter
                }
                .padding(24)
            }
            .appScreenBackground()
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
                Text("导入会用备份内容覆盖当前全部账本数据，且无法撤销。")
            }
            .alert("操作失败", isPresented: backupErrorBinding) {
                Button("好", role: .cancel) { backupErrorMessage = nil }
            } message: {
                Text(backupErrorMessage ?? "请稍后再试")
            }
#if DEBUG
            .sheet(item: visionComparisonBinding) { result in
                visionComparisonSheet(result)
            }
#endif
        }
    }

    // MARK: - DeepSeek

    private var fishSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("鱼的电脑").font(.title3.weight(.bold))
            Text(fishHost.isEmpty ? "在电脑的小票校对页获取配对码。电脑不可用时，拍照会使用手机识别。" : "已配对 · " + fishHost)
                .font(.footnote)
            SecureField("粘贴局域网配对码", text: $fishPairCode)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack {
                Button("配对") {
                    do {
                        let pairing = try FishPairing(fishPairCode)
                        try FishPairing.store.saveAPIKey(fishPairCode.trimmingCharacters(in: .whitespacesAndNewlines))
                        fishHost = pairing.base.host ?? ""
                        fishPairCode = ""; fishFeedback = "配对已保存。"
                    } catch { fishFeedback = "配对码无效，或钥匙串无法保存。" }
                }.disabled(fishPairCode.isEmpty)
                if !fishHost.isEmpty {
                    Button("测试连接") {
                        Task {
                            do {
                                guard let client = FishReceiptClient.configured() else { throw FishReceiptError.invalidPairing }
                                try await client.available(); fishFeedback = "已连接鱼的电脑。"
                            } catch { fishFeedback = "连接失败，请检查 Wi-Fi 和电脑校对页。" }
                        }
                    }
                    Button("解除配对") {
                        do { try FishPairing.store.saveAPIKey(""); fishHost = ""; fishFeedback = "已改用手机识别。" }
                        catch { fishFeedback = "未能清除配对。" }
                    }
                }
            }
            if !fishFeedback.isEmpty { Text(fishFeedback).font(.footnote) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var apiSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 无障碍字号下把状态徽章挪到下一行：并排时标题只剩三四个字的宽度，
            // "DeepSeek" 会被硬拆成 "Dee / pSeek / k"，徽章自己也竖成一列。
            AdaptiveHStack(spacing: 10, alignment: .center) {
                HStack(spacing: 10) {
                    sectionIcon("sparkles", tint: Color(hex: AppTheme.alexHex))
                    Text("DeepSeek 解析")
                        .font(.title3.weight(.bold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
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
                .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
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
        .appCard(cornerRadius: Radius.card, padding: 20)
    }

    private var apiKeyStatusChip: some View {
        let isConfigured = !viewModel.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Text(isConfigured ? "已配置" : "未配置")
            .font(.fieldLabel)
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

#if DEBUG
    // MARK: - 开发对照

    private var visionDiagnosticSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                sectionIcon("eye", tint: Color(hex: AppTheme.warmHex))
                Text("开发工具：视觉解析对照")
                    .font(.title3.weight(.bold))
            }

            Text("选同一张小票，先跑纯 OCR 文本解析，再让视觉模型根据照片纠正，两份 JSON 会并排显示。")
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
                .fixedSize(horizontal: false, vertical: true)

            PhotosPicker(selection: $visionComparisonPhoto, matching: .images) {
                HStack(spacing: 8) {
                    if viewModel.isRunningVisionComparison {
                        ProgressView().controlSize(.small)
                        Text("正在跑两路解析…")
                    } else {
                        Image(systemName: "photo.badge.magnifyingglass")
                        Text("选照片开始对照")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(AppTheme.chipTint)
                .clipShape(Capsule())
            }
            .disabled(viewModel.isRunningVisionComparison)
            .onChange(of: visionComparisonPhoto) { _, item in
                guard let item else { return }
                Task {
                    defer { visionComparisonPhoto = nil }
                    guard let data = try? await item.loadTransferable(type: Data.self) else {
                        viewModel.reportVisionComparisonPhotoLoadFailure()
                        return
                    }
                    await viewModel.runVisionComparison(imageData: data)
                }
            }

            if let error = viewModel.visionComparisonError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .appCard(cornerRadius: Radius.card, padding: 20)
    }

    private var visionComparisonBinding: Binding<ReceiptVisionComparisonResult?> {
        Binding(
            get: { viewModel.visionComparisonResult },
            set: { value in
                if value == nil { viewModel.clearVisionComparison() }
            }
        )
    }

    private func visionComparisonSheet(_ result: ReceiptVisionComparisonResult) -> some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 16) {
                    diagnosticJSONColumn(title: "纯文本解析", json: result.textOnlyJSON)
                    diagnosticJSONColumn(
                        title: "视觉纠正",
                        json: result.visionJSON ?? "调用失败，已保留纯文本结果。\n\(result.visionFailure ?? "未知错误")"
                    )
                }
                .padding(20)
            }
            .navigationTitle("视觉解析对照")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { viewModel.clearVisionComparison() }
                }
            }
        }
    }

    private func diagnosticJSONColumn(title: String, json: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            Text(json)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(width: 320, alignment: .topLeading)
        .background(AppTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))
    }
#endif

    // MARK: - 偏好

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                sectionIcon("slider.horizontal.3", tint: AppTheme.primary)
                Text("偏好")
                    .font(.title3.weight(.bold))
            }

            VStack(spacing: 0) {
                // 无障碍字号下换轴：USD/RMB 两段的段宽是 @ScaledMetric，AX5 下整个
                // 胶囊要 350pt 开外，和标签并排就顶穿了卡片——而且撑破的是整页宽度，
                // 标题和别的卡片会跟着一起被裁。
                AdaptiveHStack(alignment: .center) {
                    Text("默认货币")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    CurrencySegmentedControl(selection: Binding(
                        get: { viewModel.defaultCurrency },
                        set: { viewModel.updateDefaultCurrency($0) }
                    ))
                    .accessibilityLabel("默认货币")
                }
                .padding(.vertical, 12)

                if let ledgerViewModel {
                    Divider()
                        .overlay(AppTheme.lineSoft)
                    AdaptiveHStack(alignment: .center) {
                        Text("默认付款人")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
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
        .appCard(cornerRadius: Radius.card, padding: 20)
    }

    // MARK: - 商品档案

    /// 商品档案入口。小票只有价格，重量和营养得自己填一次。
    @ViewBuilder
    private var pantrySection: some View {
        if let ledgerViewModel {
            let gapCount = ledgerViewModel.pantryProfileGaps.count
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    sectionIcon("scalemass", tint: Color(hex: AppTheme.selfHex))
                    Text("商品档案")
                        .font(.title3.weight(.bold))
                    Spacer()
                }

                Text("填一次重量和营养，以后每次买同一样东西都自动算。按花钱多少排序，从上往下填。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)

                Button {
                    showPantryProfiles = true
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(gapCount > 0 ? "还有 \(gapCount) 个商品没填" : "都填齐了")
                                .font(.subheadline.weight(.semibold))
                            Text("已填 \(ledgerViewModel.pantryProfiles.count) 条")
                                .font(.caption)
                                .foregroundStyle(AppTheme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.fieldLabel)
                            .foregroundStyle(AppTheme.muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(AppTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 定期账单

    /// 入口放设置而不是账本：这是模板配置（填一次、到期自动入账），
    /// 跟商品档案同类；账本页只翻已经落地的记录。
    @ViewBuilder
    private var recurringBillsSection: some View {
        if let ledgerViewModel {
            let pendingCount = ledgerViewModel.pendingRecurringAmountEntries.count
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    sectionIcon("calendar", tint: Color(hex: AppTheme.warmHex))
                    Text("定期账单")
                        .font(.title3.weight(.bold))
                    Spacer()
                }

                Text("房租、水电、订阅每月不用重录。固定金额到期直接入账，浮动金额等你填。")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)

                Button {
                    showRecurringBills = true
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ledgerViewModel.recurringBills.isEmpty ? "还没有定期账单" : "已设 \(ledgerViewModel.recurringBills.count) 条")
                                .font(.subheadline.weight(.semibold))
                            Text(pendingCount > 0 ? "\(pendingCount) 笔待填金额" : "到期自动入账")
                                .font(.caption)
                                .foregroundStyle(AppTheme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.fieldLabel)
                            .foregroundStyle(AppTheme.muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(AppTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.compact, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 成员

    @ViewBuilder
    private var membersSection: some View {
        if let ledgerViewModel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    sectionIcon("person.2", tint: Color(hex: AppTheme.miaHex))
                    Text("成员")
                        .font(.title3.weight(.bold))
                    Spacer()
                    Button {
                        showAddPerson = true
                    } label: {
                        AddButtonLabel()
                            .font(.subheadline.weight(.semibold))
                            .background(AppTheme.chipTint)
                            .foregroundStyle(AppTheme.primary)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加成员")
                }

                if ledgerViewModel.people.isEmpty {
                    EmptyStateView(
                        icon: "person.badge.plus",
                        title: "还没有成员，点右上角 + 添加；分账时也可以随时添加",
                        tint: Color(hex: AppTheme.miaHex)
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
            .appCard(cornerRadius: Radius.card, padding: 20)
        }
    }

    // MARK: - 月度预算

    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                sectionIcon("target", tint: Color(hex: AppTheme.warmHex))
                Text("月度预算")
                    .font(.title3.weight(.bold))
            }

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
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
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
                        .frame(maxWidth: 120, alignment: .trailing)
                    }
                    .padding(.vertical, 12)

                    if index < Currency.allCases.count - 1 {
                        Divider().overlay(AppTheme.lineSoft)
                    }
                }
            }
        }
        .appCard(cornerRadius: Radius.card, padding: 20)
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
                    sectionIcon("externaldrive", tint: Color(hex: AppTheme.benHex))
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
            .appCard(cornerRadius: Radius.card, padding: 20)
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

    /// 每个 section 一个颜色，而不是六个一样的绿圆。
    ///
    /// 调色板里本来就有六个色，之前全app只用了主题绿一个，白白浪费。
    /// 设置页是最适合上色的地方：六个 section 彼此无关、需要快速定位，
    /// 颜色在这儿是**导航线索**而不是装饰——扫一眼就知道「橙色那块是预算」。
    /// 取值仍然全部来自既有调色板，不新增色相。
    private func sectionIcon(_ systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(tint.opacity(0.16))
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
