import SwiftUI

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            Form {
                SecureField("DeepSeek API Key", text: .constant(""))
                Picker("默认货币", selection: .constant("USD")) {
                    Text("USD").tag("USD")
                    Text("RMB").tag("RMB")
                }
            }
            .navigationTitle("设置")
        }
    }
}
