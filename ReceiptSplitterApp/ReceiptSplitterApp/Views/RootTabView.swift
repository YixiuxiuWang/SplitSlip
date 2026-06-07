import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            RecordView()
                .tabItem { Label("记一笔", systemImage: "camera.circle") }
            LedgerView()
                .tabItem { Label("账本", systemImage: "person.2.circle") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.circle") }
        }
    }
}
