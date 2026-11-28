import Combine
import SwiftUI
import UIKit

private enum RootTab: Hashable {
    case record
    case ledger
    case stats
    case settings
}

struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: RootTab
    @State private var ledgerViewModel: LedgerViewModel
    @State private var settingsViewModel: SettingsViewModel
    @State private var isKeyboardVisible = false
    @StateObject private var fishPairing = FishWeChatPairing()

    init(ledgerStateStore: LedgerStateStoring? = nil) {
        _selectedTab = State(initialValue: .record)
        _ledgerViewModel = State(initialValue: LedgerViewModel(storage: ledgerStateStore ?? UserDefaultsLedgerStateStore()))
        _settingsViewModel = State(initialValue: SettingsViewModel())
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            RecordView(ledgerViewModel: ledgerViewModel, defaultCurrency: settingsViewModel.defaultCurrency,
                       autoPickup: selectedTab == .record && scenePhase == .active, pairingEpoch: fishPairing.pairedEpoch) {
                selectedTab = .ledger
            }
            .tag(RootTab.record)
            .toolbar(.hidden, for: .tabBar)
            LedgerView(viewModel: ledgerViewModel)
                .tag(RootTab.ledger)
                .toolbar(.hidden, for: .tabBar)
            SpendStatsView(viewModel: ledgerViewModel, settingsViewModel: settingsViewModel)
                .tag(RootTab.stats)
                .toolbar(.hidden, for: .tabBar)
            SettingsView(viewModel: settingsViewModel, ledgerViewModel: ledgerViewModel)
                .tag(RootTab.settings)
                .toolbar(.hidden, for: .tabBar)
        }
        .environmentObject(fishPairing)
        .task(id: scenePhase) {
            if scenePhase == .active { await fishPairing.run() }
        }
        .safeAreaInset(edge: .top) {
            if let code = fishPairing.shownCode {
                HStack {
                    Text("在微信回复鱼「配对 " + code + "」").textSelection(.enabled)
                    ShareLink(item: "配对 " + code) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("分享给鱼")
                }.padding(8).background(.regularMaterial)
            }
        }
        .safeAreaInset(edge: .bottom) {
            // Slide the bar away while typing; a floating capsule hovering on
            // top of the keyboard reads as a glitch, not a design choice.
            if !isKeyboardVisible {
                GlassTabBar(selection: $selectedTab)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .appRootEnvironment()
        .onAppear {
            ledgerViewModel.generateDueRecurringBills()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                ledgerViewModel.generateDueRecurringBills()
            } else {
                ledgerViewModel.flushPendingSave()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.snappy(duration: 0.25)) { isKeyboardVisible = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.snappy(duration: 0.25)) { isKeyboardVisible = false }
        }
    }
}

/// Custom floating glass tab bar. Replaces the opaque system bar with a
/// translucent capsule so the themed background weaves behind it. Driven by the
/// same `selectedTab` binding, so the `TabView` still owns per-tab state.
private struct GlassTabBar: View {
    @Binding var selection: RootTab
    @Namespace private var pillNamespace

    private struct Item: Identifiable {
        let tab: RootTab
        let icon: String
        let label: String
        var id: RootTab { tab }
    }

    private let items: [Item] = [
        Item(tab: .record, icon: "camera", label: "录入"),
        Item(tab: .ledger, icon: "person.2", label: "账本"),
        Item(tab: .stats, icon: "chart.pie", label: "统计"),
        Item(tab: .settings, icon: "gearshape", label: "设置")
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                        selection = item.tab
                    }
                } label: {
                    let isSelected = selection == item.tab
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 18, weight: .semibold))
                            .symbolVariant(isSelected ? .fill : .none)
                            .symbolEffect(.bounce, value: isSelected)
                        Text(item.label)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(isSelected ? AppTheme.primary : AppTheme.quiet)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        // Shared geometry so the pill glides between tabs
                        // instead of blinking out and back in.
                        if isSelected {
                            Capsule()
                                .fill(AppTheme.primary.opacity(0.14))
                                .matchedGeometryEffect(id: "selection-pill", in: pillNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(selection == item.tab ? .isSelected : [])
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().stroke(AppTheme.line.opacity(0.6), lineWidth: 1)
        }
        .shadow(color: AppTheme.ink.opacity(0.12), radius: 16, x: 0, y: 8)
        .padding(.horizontal, 28)
        .padding(.bottom, 4)
        .sensoryFeedback(.selection, trigger: selection)
    }
}
