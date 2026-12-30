import Combine
import ReceiptSplitterCore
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
    @State private var moveFile: MoveFile?
    @State private var isKeyboardVisible = false
    @StateObject private var fishPairing = FishWeChatPairing()
    @EnvironmentObject private var fishSession: FishManualSession

    init(ledger: LedgerViewModel) {
        if ledger.readOnlyReason == nil { ledger.moveHistory?.project(to: .standard) }
        _selectedTab = State(initialValue: .record)
        _ledgerViewModel = State(initialValue: ledger)
        _settingsViewModel = State(initialValue: SettingsViewModel())
    }

    var body: some View {
        Group { content }
            .onOpenURL { url in
                if url.isFileURL && url.pathExtension.lowercased() == "json" && ledgerViewModel.readOnlyReason == nil {
                    moveFile = MoveFile(url: url)
                }
            }
            .sheet(item: $moveFile) { file in
                NavigationStack { MoveFlow(ledger: ledgerViewModel, settings: settingsViewModel, file: file) }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active, ledgerViewModel.readOnlyReason == nil, moveFile == nil else { return }
                let drop = MoveFile.drop
                if await Task.detached(operation: { FileManager.default.fileExists(atPath: drop.path) }).value,
                   moveFile == nil { moveFile = MoveFile(url: drop) }
            }
            .task(id: scenePhase == .active) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    fishSession.start(ledgerViewModel)
                    if fishSession.waiting == .unpaired { fishPairing.requestCheck() }
                    do { try await Task.sleep(for: .seconds(20)) } catch { return }
                }
            }
            .onChange(of: fishPairing.pairedEpoch) { _, _ in fishSession.start(ledgerViewModel) }
    }

    @ViewBuilder private var content: some View {
        if let reason = ledgerViewModel.readOnlyReason {
            // Keep editing, import/export and automatic work out of the view hierarchy.
            List {
                Section {
                    Label("账本只读", systemImage: "lock.fill").font(.headline)
                    switch reason {
                    case .preview:
                        Text("无法核对原账。这里只能查看备用记录，内容可能不全。")
                    case .unavailable:
                        Text("暂时读不到原账，没有新建空账本。")
                    case .unverifiedWrite:
                        Text("上次保存的结果还没确认。请先别重复记账。")
                    }
                    Text("编辑、导入、导出和同步已暂停。请关闭并重新打开应用，再核对账本。")
                }
                if reason == .preview {
                    Section("成员") {
                        ForEach(ledgerViewModel.people, id: \.id) { Text($0.name) }
                    }
                    Section("备用账单") {
                        ForEach(ledgerViewModel.receipts, id: \.id) { receipt in
                            LabeledContent {
                                Text(Money(minorUnits: receipt.rawTotalMinor, currency: receipt.currency).displayString)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(receipt.merchantName)
                                    Text(receipt.date, style: .date).font(.caption)
                                }
                            }
                        }
                    }
                }
            }
        } else {
            interactiveTabs
        }
    }

    private var interactiveTabs: some View {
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
        .task(id: scenePhase == .active ? fishPairing.checkID : nil) {
            if scenePhase == .active { await fishSession.runPairing(fishPairing) }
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
                if newPhase == .background { fishSession.received = 0 }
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
