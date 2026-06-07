import SwiftUI

struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()
    @State private var saveMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("DeepSeek") {
                    SecureField("API Key", text: $viewModel.apiKey)
                    if let saveMessage {
                        Text(saveMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("默认设置") {
                    Picker("默认货币", selection: .constant("USD")) {
                        Text("USD").tag("USD")
                        Text("RMB").tag("RMB")
                    }
                }
            }
            .navigationTitle("设置")
            .toolbar {
                Button("保存") {
                    do {
                        try viewModel.saveAPIKey()
                        saveMessage = "已保存"
                    } catch {
                        saveMessage = "保存失败"
                    }
                }
            }
        }
    }
}
