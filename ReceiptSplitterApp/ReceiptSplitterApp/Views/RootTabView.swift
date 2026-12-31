import Combine
import ReceiptSplitterCore
import SwiftUI
import UIKit

private struct ShowLedgerAfterMove: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable () -> Void = {}
}

extension EnvironmentValues {
    var showLedgerAfterMove: @MainActor @Sendable () -> Void {
        get { self[ShowLedgerAfterMove.self] }
        set { self[ShowLedgerAfterMove.self] = newValue }
    }
}

private enum RootTab: Hashable {
    case record
    case ledger
    case stats
    case settings
}

struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var savedNotice: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedTab: RootTab
    @State private var ledgerViewModel: LedgerViewModel
    @State private var settingsViewModel: SettingsViewModel
    @State private var moveFile: MoveFile?
    @State private var isKeyboardVisible = false
    @StateObject private var fishPairing = FishWeChatPairing()
    @EnvironmentObject private var fishSession: FishManualSession

    init(ledger: LedgerViewModel) {
        #if DEBUG && targetEnvironment(simulator)
        let defaults = FishUIFixture.current == nil ? UserDefaults.standard : FishUIFixture.defaults
        if ledger.readOnlyReason == nil { ledger.moveHistory?.project(to: defaults) }
        #else
        if ledger.readOnlyReason == nil { ledger.moveHistory?.project(to: .standard) }
        #endif
        _selectedTab = State(initialValue: .record)
        _ledgerViewModel = State(initialValue: ledger)
        _settingsViewModel = State(initialValue: SettingsViewModel())
    }

    var body: some View {
        Group { content }
            .onOpenURL { url in
                #if DEBUG && targetEnvironment(simulator)
                guard FishUIFixture.current == nil else { return }
                #endif
                if url.isFileURL && url.pathExtension.lowercased() == "json" && ledgerViewModel.readOnlyReason == nil {
                    moveFile = MoveFile(url: url)
                }
            }
            .sheet(item: $moveFile) { file in
                NavigationStack { MoveFlow(ledger: ledgerViewModel, settings: settingsViewModel, file: file).migrationPage() }
            }
            .environment(\.showLedgerAfterMove, { selectedTab = .ledger })
            .task(id: scenePhase) {
                guard scenePhase == .active, ledgerViewModel.readOnlyReason == nil, moveFile == nil else { return }
                let drop = MoveFile.drop
                if await Task.detached(operation: { FileManager.default.fileExists(atPath: drop.path) }).value,
                   moveFile == nil { moveFile = MoveFile(url: drop) }
            }
            .task(id: scenePhase == .active) {
                #if DEBUG && targetEnvironment(simulator)
                guard FishUIFixture.current == nil else { return }
                #endif
                guard scenePhase == .active else { return }
                await fishSession.runForeground(ledgerViewModel, pairing: fishPairing)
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
                                    Text(receipt.merchantName.shopTitle)
                                    Text(AppDateFormat.receiptDate(receipt.date)).font(.caption)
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
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    savedNotice = UUID()
                }
                UIAccessibility.post(notification: .announcement, argument: "记好一笔")
            }
            .tag(RootTab.record)
            .toolbar(.hidden, for: .tabBar)
            LedgerView(viewModel: ledgerViewModel, showingSavedNotice: savedNotice != nil)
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
            #if DEBUG && targetEnvironment(simulator)
            guard FishUIFixture.current == nil else { return }
            #endif
            if scenePhase == .active { await fishSession.runPairing(fishPairing) }
        }
        .overlay(alignment: .bottom) {
            if savedNotice != nil && selectedTab == .ledger {
                HStack(spacing: Space.sm) {
                    FishFigure(pose: .done, width: 56)
                    Text("记好一笔").font(.headline).foregroundStyle(AppTheme.onHero)
                }
                .padding(.vertical, Space.xs)
                .padding(.horizontal, Space.lg)
                .background(AppTheme.heroBottom, in: Capsule())
                .padding(.bottom, Space.sm)
                .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .task(id: savedNotice) {
            guard let notice = savedNotice else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled && savedNotice == notice { savedNotice = nil }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isKeyboardVisible {
                OceanTabBar(selection: $selectedTab)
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
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
    }
}

private struct OceanTabBar: View {
    @Binding var selection: RootTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Item: Identifiable {
        let tab: RootTab
        let icon: String
        let label: String
        var id: RootTab { tab }
    }

    private let items: [Item] = [
        Item(tab: .record, icon: "camera", label: "录入"),
        Item(tab: .ledger, icon: "book.closed", label: "账本"),
        Item(tab: .stats, icon: "chart.bar", label: "统计"),
        Item(tab: .settings, icon: "gearshape", label: "设置")
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        selection = item.tab
                    }
                } label: {
                    let isSelected = selection == item.tab
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 21, weight: .semibold))
                            .symbolVariant(isSelected ? .fill : .none)
                        Text(item.label)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(isSelected ? AppTheme.primary : AppTheme.quiet)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.sm)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(selection == item.tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, Space.md)
        .background(AppTheme.surface, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) { Divider().overlay(AppTheme.lineSoft) }
        .sensoryFeedback(.selection, trigger: selection)
    }
}
