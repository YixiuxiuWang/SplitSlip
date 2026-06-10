import SwiftUI
import ReceiptSplitterCore

struct SettingsView: View {
    @State var viewModel: SettingsViewModel
    @State private var saveMessage: String?

    init(viewModel: SettingsViewModel = SettingsViewModel()) {
        _viewModel = State(initialValue: viewModel)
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
                }
                .padding(24)
            }
            .appScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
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
                .frame(width: 150)
            }
            .appCard(cornerRadius: 18, padding: 16)
        }
    }
}
