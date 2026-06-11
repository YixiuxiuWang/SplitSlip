import SwiftUI

private enum RootTab {
    case record
    case ledger
    case stats
    case settings
}

struct RootTabView: View {
    @State private var selectedTab: RootTab
    @State private var ledgerViewModel: LedgerViewModel
    @State private var settingsViewModel: SettingsViewModel

    init(ledgerStateStore: LedgerStateStoring? = nil) {
        _selectedTab = State(initialValue: .record)
        _ledgerViewModel = State(initialValue: LedgerViewModel(storage: ledgerStateStore ?? UserDefaultsLedgerStateStore()))
        _settingsViewModel = State(initialValue: SettingsViewModel())
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            RecordView(ledgerViewModel: ledgerViewModel, defaultCurrency: settingsViewModel.defaultCurrency) {
                selectedTab = .ledger
            }
                .tabItem { Label("录入", systemImage: "camera.circle") }
                .tag(RootTab.record)
            LedgerView(viewModel: ledgerViewModel)
                .tabItem { Label("账本", systemImage: "person.2.circle") }
                .tag(RootTab.ledger)
            SpendStatsView(viewModel: ledgerViewModel)
                .tabItem { Label("统计", systemImage: "chart.pie") }
                .tag(RootTab.stats)
            SettingsView(viewModel: settingsViewModel, ledgerViewModel: ledgerViewModel)
                .tabItem { Label("设置", systemImage: "gearshape.circle") }
                .tag(RootTab.settings)
        }
        .tint(AppTheme.primary)
    }
}
