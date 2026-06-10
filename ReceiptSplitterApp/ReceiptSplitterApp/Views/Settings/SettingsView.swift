import SwiftUI
import ReceiptSplitterCore

struct SettingsView: View {
    @State var viewModel: SettingsViewModel
    let ledgerViewModel: LedgerViewModel?
    @State private var saveMessage: String?
    @State private var editingPerson: Person?
    @ScaledMetric(relativeTo: .body) private var currencyPickerWidth: CGFloat = 150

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
                        Text("本机保存 API Key，不使用 iCloud")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.muted)
                    }

                    apiSection
                    localSection
                    defaultSection
                    membersSection
                }
                .padding(24)
            }
            .appScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $editingPerson) { person in
                EditPersonSheet(person: person) { name, themeColorHex in
                    ledgerViewModel?.updatePerson(id: person.id, name: name, themeColorHex: themeColorHex) ?? false
                }
            }
        }
    }

    private var apiSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("DeepSeek")
                .font(.title3.weight(.bold))
            Text("API Key 存在本机 Keychain，用于把 OCR 文本整理成小票项目。")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
            HStack {
                SecureField("API Key", text: $viewModel.apiKey)
                    .textInputAutocapitalization(.never)
                    .font(.subheadline)
                Button("保存") {
                    do {
                        try viewModel.saveAPIKey()
                        saveMessage = "已保存"
                    } catch {
                        saveMessage = "保存失败"
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(AppTheme.primary)
                .clipShape(Capsule())
            }
            .padding(12)
            .background(AppTheme.surfaceTint)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            if let saveMessage {
                Text(saveMessage)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
            }
        }
        .appCard(cornerRadius: 24, padding: 20)
    }

    private var localSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("本机账本")
                .font(.headline)
            Text("数据保存在这台设备上；没有开发者账号也不需要 iCloud。")
                .font(.subheadline)
                .foregroundStyle(AppTheme.muted)
        }
        .appCard(cornerRadius: 22, padding: 18)
    }

    private var defaultSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("默认设置")
                .font(.title3.weight(.bold))
            HStack {
                Text("默认货币")
                    .font(.headline)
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
            .appCard(cornerRadius: 18, padding: 16)

            if let ledgerViewModel {
                HStack {
                    Text("默认付款人")
                        .font(.headline)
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
                .appCard(cornerRadius: 18, padding: 16)
            }
        }
    }

    @ViewBuilder
    private var membersSection: some View {
        if let ledgerViewModel, !ledgerViewModel.people.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("成员管理")
                    .font(.title3.weight(.bold))
                Text("点按成员可修改名字和主题色")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)

                ForEach(ledgerViewModel.people) { person in
                    Button {
                        editingPerson = person
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Color(hex: person.themeColorHex))
                                .frame(width: 36, height: 36)
                                .overlay {
                                    Text(String(person.name.prefix(1)))
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            Text(person.name)
                                .font(.headline)
                                .foregroundStyle(AppTheme.ink)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppTheme.quiet)
                        }
                        .appCard(cornerRadius: 18, padding: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func resolvedDefaultPayerId(ledgerViewModel: LedgerViewModel) -> UUID {
        let validIds = Set(([ledgerViewModel.selfPerson] + ledgerViewModel.people).map(\.id))
        if let payerId = viewModel.defaultPayerId, validIds.contains(payerId) {
            return payerId
        }
        return ledgerViewModel.selfPerson.id
    }
}

private struct EditPersonSheet: View {
    @Environment(\.dismiss) private var dismiss
    let person: Person
    let onSave: (String, String) -> Bool

    @State private var name: String
    @State private var selectedColorHex: String

    init(person: Person, onSave: @escaping (String, String) -> Bool) {
        self.person = person
        self.onSave = onSave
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
        }
    }
}
