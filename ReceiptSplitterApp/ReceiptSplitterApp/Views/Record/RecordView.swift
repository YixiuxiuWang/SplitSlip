import SwiftUI
import PhotosUI
import ReceiptSplitterCore
import UIKit

struct RecordView: View {
    let ledgerViewModel: LedgerViewModel
    let defaultCurrency: Currency
    let autoPickup: Bool
    let pairingEpoch: Int
    let onReceiptSaved: () -> Void

    @State private var viewModel: RecordViewModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showManualEntry = false
    @State private var showReview = false
    @State private var showCamera = false
    @State private var showPhotoPicker = false
    @State private var showPhotoConflict = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var pendingSource: ReceiptSource = .photo
    @State private var showPendingRecurring = false
    @EnvironmentObject private var fishSession: FishManualSession
    @EnvironmentObject private var fishPairing: FishWeChatPairing
    @State private var confirmDiscard = false
    @State private var confirmDesktopDiscard = false

    init(ledgerViewModel: LedgerViewModel, defaultCurrency: Currency, autoPickup: Bool = false, pairingEpoch: Int = 0, onReceiptSaved: @escaping () -> Void) {
        self.ledgerViewModel = ledgerViewModel
        self.defaultCurrency = defaultCurrency
        self.autoPickup = autoPickup
        self.pairingEpoch = pairingEpoch
        self.onReceiptSaved = onReceiptSaved
        _viewModel = State(initialValue: RecordViewModel(selectedCurrency: defaultCurrency))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    VStack(alignment: .leading, spacing: Space.lg) {
                        captureOptions
                        syncPanel
                        pendingPanel
                        recentlyRecorded
                    }
                    .padding(.horizontal, Space.lg)
                }
                .padding(.bottom, Space.xxl)
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .oceanScreen()
            .toolbar(.hidden, for: .navigationBar)
            }
            .navigationDestination(isPresented: $showManualEntry) {
                ManualReceiptEntryView(ledgerViewModel: ledgerViewModel, defaultCurrency: defaultCurrency, onReceiptSaved: handleReceiptSaved)
            }
            .navigationDestination(isPresented: $showPendingRecurring) {
                PendingRecurringAmountsView(ledgerViewModel: ledgerViewModel)
            }
            .navigationDestination(isPresented: $showReview) {
                if let parsedReceipt = viewModel.parsedReceipt {
                    ReceiptReviewView(
                        viewModel: ReceiptReviewViewModel(
                            parsedReceipt: parsedReceipt,
                            ocrLayout: viewModel.lastOCRLayout,
                            desktopChecked: viewModel.desktopTicket != nil
                        ),
                        ledgerViewModel: ledgerViewModel,
                        source: pendingSource,
                        importedID: viewModel.receiptIdentity,
                        desktopRevision: viewModel.receiptIdentity.map { _ in viewModel.desktopTicket?.revision ?? 0 },
                        desktopChecked: viewModel.desktopTicket != nil,
                        debugOCRLayout: viewModel.lastOCRLayout,
                        debugOCRDiagnostics: viewModel.lastOCRDiagnostics,
                        onReceiptSaved: handleReceiptSaved
                    )
                }
            }
            .task(id: autoPickup ? pairingEpoch : -1) {
                guard autoPickup, !showManualEntry, !showCamera, !showReview,
                      FishReceiptClient.configured() != nil else { return }
                await collectDesktop(quietly: true)
            }
            .sheet(isPresented: $showCamera) {
                CameraCaptureView { image in
                    Task {
                        guard viewModel.canStartPhoto else {
                            showPhotoConflict = true
                            return
                        }
                        pendingSource = .photo
                        await viewModel.process(image: image)
                    }
                }
                .ignoresSafeArea()
                .environmentObject(fishPairing)
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                loadPhoto(newItem)
            }
            .alert("这张照片还没录入", isPresented: $showPhotoConflict) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("请先处理当前小票，再重新拍照或选图。")
            }
            .onChange(of: viewModel.parsedReceipt) { _, newReceipt in
                showReview = newReceipt != nil
            }
            .onChange(of: defaultCurrency) { _, newCurrency in
                guard viewModel.parsedReceipt == nil, !viewModel.isProcessing else { return }
                viewModel.selectedCurrency = newCurrency
            }
        }
        .environment(viewModel)
    }

    private var needsNewPickup: Bool {
        guard let photo = viewModel.desktopPhoto else { return false }
        return fishSession.needsPickup(photo)
    }

    private var discardDesktopButton: some View {
        Button("放弃小票预览", role: .destructive) { confirmDesktopDiscard = true }
            .confirmationDialog("放弃这张小票的预览？", isPresented: $confirmDesktopDiscard, titleVisibility: .visible) {
                if needsNewPickup {
                    Button("放弃旧预览并重新收取", role: .destructive) {
                        viewModel.discardDesktopPreview()
                        Task { await collectDesktop() }
                    }
                }
                Button("只放弃预览", role: .destructive) { viewModel.discardDesktopPreview() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("不会记账，鱼还会保留这张小票。")
            }
    }

    private func collectDesktop(quietly: Bool = false) async {
        guard viewModel.canStartPhoto, !showCamera, !showPhotoPicker, selectedPhotoItem == nil else { return }
        guard let snapshot = try? ledgerViewModel.durableFishSnapshot() else {
            if !quietly { viewModel.errorMessage = "还不能核对手机账本，请稍后再收取。" }
            return
        }
        var saved: [UUID: Int] = [:]
        for receipt in snapshot.receipts { saved[receipt.id] = receipt.desktopRevision ?? 0 }
        await viewModel.collectDesktop(savedRevisions: saved, retired: Set(snapshot.retiredFishIDs ?? []),
                                       quietly: quietly)
    }

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            viewModel.errorMessage = "当前设备不支持相机，请使用上传或手动录入"
            return
        }

        showCamera = true
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        selectedPhotoItem = nil
        let load = viewModel.loadPhoto {
            try await item.loadTransferable(type: Data.self)
        }
        guard load != nil else {
            showPhotoConflict = true
            return
        }
        pendingSource = .upload
    }

    private var hasPendingRecurring: Bool {
        !ledgerViewModel.pendingRecurringAmountEntries.isEmpty
    }

    private struct CaptureButtonStyle: ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .brightness(configuration.isPressed ? -0.14 : 0)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }

    private var captureOptions: some View {
        AdaptivePair(stacked: typeSize.isAccessibilitySize) {
            Button { showPhotoPicker = true } label: {
                captureTile("从相册上传", icon: "photo.on.rectangle.angled")
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            Button { showManualEntry = true } label: {
                captureTile("手动录入", icon: "square.and.pencil")
            }
        }
        .buttonStyle(CaptureButtonStyle())
        .disabled(!viewModel.canStartPhoto)
        .moduleCard()
    }

    private func captureTile(_ title: String, icon: String) -> some View {
        VStack(spacing: Space.sm) {
            Image(systemName: icon).font(.title2.weight(.semibold))
                .foregroundStyle(AppTheme.primary).accessibilityHidden(true)
            Text(title).font(.rowTitle)
        }
        .padding(.vertical, Space.xs)
        .moduleTile()
    }

    private var syncStatus: String {
        if fishSession.busy { return "同步中" }
        switch fishSession.waiting {
        case .unpaired: return fishSession.issue == .permission ? "请检查权限" : "没配对"
        case .offline: return "没连上电脑"
        case .weChat, .resend: return "待核对"
        case nil:
            guard fishSession.issue == nil, fishSession.phase == .synced,
                  let aligned = fishSession.lastAligned else { return "待同步" }
            return "上次同步 " + AppDateFormat.timestamp(aligned)
        }
    }

    private var syncPanel: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if let notice = FishCopy.arrivals(fishSession.received) {
                NavigationLink(notice) {
                    FishArrivals(ledger: ledgerViewModel)
                        .environmentObject(fishPairing)
                }.font(.footnote).fixedSize(horizontal: false, vertical: true)
            }

            MoveInbox(ledger: ledgerViewModel)
            NavigationLink { FishSyncView(ledger: ledgerViewModel) } label: {
                AdaptiveHStack(spacing: Space.sm, alignment: .center) {
                    HStack(spacing: Space.sm) {
                        ModuleIcon(symbol: "arrow.triangle.2.circlepath")
                        Text("跟鱼同步").font(.cardTitle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: Space.sm) {
                        Text(syncStatus).font(.supporting)
                        Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
                    }.foregroundStyle(AppTheme.muted)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if fishSession.waiting != .unpaired || (viewModel.desktopPhoto != nil && !needsNewPickup) {
                RowRule(iconSize: 0)
                Button {
                    if viewModel.desktopPhoto == nil {
                        Task { await collectDesktop() }
                    } else if needsNewPickup {
                        confirmDesktopDiscard = true
                    } else {
                        showReview = true
                    }
                } label: {
                    LedgerDataRow(viewModel.desktopPhoto == nil ? "收取鱼校对的小票" :
                        (needsNewPickup ? "重新收取小票" : "继续校对小票"), nil, "tray.and.arrow.down")
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isProcessing || viewModel.hasPhoneDraft)
            }
            if viewModel.desktopPhoto != nil && !viewModel.isProcessing {
                discardDesktopButton
            }
            if needsNewPickup {
                Text("配对已变，请重新收取小票。").font(.footnote)
            } else if let notice = viewModel.desktopNotice {
                Text(notice).font(.footnote)
            }
            if viewModel.revisedSavedTicket != nil {
                Button("只保留手机版本") { Task { await viewModel.keepSavedVersion() } }
            }
            if viewModel.canUsePhoneInstead {
                Button("这张改用手机识别") { Task { await viewModel.usePhoneInstead() } }
            }
            if viewModel.canRetryParse {
                Button("用手机 OCR 文字手动校对") { viewModel.reviewPhoneOCRManually() }
            }
            if viewModel.hasPhoneDraft && !viewModel.isProcessing {
                Button("放弃手机草稿", role: .destructive) { confirmDiscard = true }
                    .confirmationDialog("放弃这张尚未保存的小票？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                        Button("放弃草稿", role: .destructive) {
                            viewModel.discardPhoneDraft()
                            selectedPhotoItem = nil
                        }
                        Button("继续校对", role: .cancel) {}
                    }
            }
        }
        .moduleCard(light: true, vertical: Space.sm)
    }

    @ViewBuilder
    private var pendingPanel: some View {
        statusContent
        let recurring = hasPendingRecurring
        if recurring || isDraftActionable {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(icon: "tray.full", title: "待处理", tint: AppTheme.primary)
                pendingRecurringEntry
                if recurring && isDraftActionable { RowRule() }
                if isDraftActionable { draftEntry }
            }
            .moduleCard()
        }
    }

    private var header: some View {
        HeroPanel(floatingCard: true) {
            let title = HeroPanelTitle(title: "记账", subtitle: "拍照、上传或手动录入")
            let currency = DarkCurrencyPicker(selection: Binding(
                get: { viewModel.selectedCurrency },
                set: { viewModel.selectedCurrency = $0 }
            ))
            let plainHeader = AdaptiveHStack(spacing: 8) {
                title
                currency
            }
            if typeSize.isAccessibilitySize {
                plainHeader
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        let fishWidth: CGFloat = 80
                        // 先给鱼留出完整宽度，露出部分不增加标题行高度。
                        title
                            .padding(.trailing, fishWidth + 16)
                            .overlay(alignment: .bottomTrailing) {
                                FishFigure(pose: .peek, width: fishWidth)
                                    .padding(.trailing, 8)
                                    .offset(y: Space.md + Space.xs)
                            }
                        currency
                    }
                    plainHeader
                }
            }
            Button(action: openCamera) {
                AdaptiveHStack(spacing: Space.lg, alignment: .center) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("拍照识别").font(.title2.bold())
                        Text("拍摄小票并识别").font(.supporting)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "camera.fill")
                        .font(.system(size: 21))
                        .frame(width: 44, height: 44)
                        .background(AppTheme.onHero, in: Circle())
                        .foregroundStyle(AppTheme.focusInk)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(AppTheme.focusInk)
                .background(LinearGradient(colors: [AppTheme.focusStart, AppTheme.focusEnd],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: Radius.module))
                .contentShape(RoundedRectangle(cornerRadius: Radius.module))
            }
            .buttonStyle(CaptureButtonStyle())
            .disabled(!viewModel.canStartPhoto)
            .padding(.bottom, Space.lg)
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        if viewModel.isProcessing {
            processingCard
        } else if let errorMessage = viewModel.errorMessage {
            Text(errorMessage)
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        } else if let advice = viewModel.captureAdvice {
            captureAdviceCard(advice)
        }
    }

    /// 识别完成但拍摄质量不足时的提示。
    ///
    /// 措辞刻意不说「失败」——结果照样往下走，用户可以直接改。这只是告诉他
    /// 「重拍一次会省掉很多手改」，因为构图带来的增益比任何后处理都大。
    private func captureAdviceCard(_ advice: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "camera.viewfinder")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.paletteColor(AppTheme.warmHex))
            Text(advice)
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .moduleCard(light: true)
    }

    private var processingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(AppTheme.primary)
                Text(viewModel.processingStatusText ?? "处理中…")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            HStack(spacing: 8) {
                ForEach(RecordViewModel.ProcessingStage.allCases, id: \.self) { stage in
                    VStack(spacing: 4) {
                        Capsule()
                            .fill(stageReached(stage) ? AppTheme.primary : AppTheme.line)
                            .frame(height: 4)
                        Text(stageTitle(stage))
                            .font(.caption2)
                            .foregroundStyle(stageReached(stage) ? AppTheme.primary : AppTheme.quiet)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .moduleCard()
        .frame(maxWidth: .infinity)
    }

    private func stageReached(_ stage: RecordViewModel.ProcessingStage) -> Bool {
        guard let current = viewModel.processingStage else { return false }
        return stage.rawValue <= current.rawValue
    }

    private func stageTitle(_ stage: RecordViewModel.ProcessingStage) -> String {
        switch stage {
        case .ocr: "识别"
        case .parsing: "解析"
        case .translating: "翻译"
        }
    }

    /// 刚记的几笔。
    ///
    /// 首屏原来下面空掉快一半。**没有直接搬「最近账单」过来**——那是账本页的活，
    /// 照搬只会让录入页变成一个更差的账本页。
    ///
    /// 这里放的是「刚扫完那笔落地了没」：扫完一张票，第一个念头是确认它记对了，
    /// 发现错了要能立刻点进去改。所以只列 3 条、可点进详情，
    /// 没有搜索、没有「全部」入口——想翻账去账本页。
    @ViewBuilder
    private var recentlyRecorded: some View {
        let recent = Array(ledgerViewModel.receipts(matching: "", currency: nil).prefix(3))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
                CardHeader(icon: "clock.fill", title: "刚记的", tint: AppTheme.primary)
                ReceiptRows(receipts: recent, ledger: ledgerViewModel)
            }
            .moduleCard()
        }
    }

    @ViewBuilder
    private var pendingRecurringEntry: some View {
        let pendingCount = ledgerViewModel.pendingRecurringAmountEntries.count
        if pendingCount > 0 {
            Button {
                showPendingRecurring = true
            } label: {
                HStack(spacing: Space.md) {
                    ZStack {
                        Circle()
                            .fill(AppTheme.chipTint)
                            .frame(width: Space.rowIcon, height: Space.rowIcon)
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 19))
                            .foregroundStyle(AppTheme.primary)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("定期账单")
                            .font(.fieldLabel)
                            .foregroundStyle(AppTheme.muted)
                        Text("\(pendingCount) 笔待填金额")
                            .font(.headline)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.quiet)
                }
                .padding(.vertical, Space.md)
            }
            .buttonStyle(CardButtonStyle())
        }
    }

    private var draftEntry: some View {
        Button(action: handleDraftTap) {
            HStack(spacing: Space.md) {
                ZStack {
                    Circle()
                        .fill(AppTheme.chipTint)
                        .frame(width: Space.rowIcon, height: Space.rowIcon)
                    Image(systemName: draftIconName)
                        .font(.system(size: 19))
                        .foregroundStyle(AppTheme.primary)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(draftCaption)
                        .font(.fieldLabel)
                        .foregroundStyle(AppTheme.muted)
                    Text(draftTitle)
                        .font(.headline)
                }
                Spacer()
                if isDraftActionable {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.quiet)
                }
            }
            .padding(.vertical, Space.md)
        }
        .buttonStyle(CardButtonStyle())
        .disabled(!isDraftActionable)
    }

    private var isDraftActionable: Bool {
        !needsNewPickup && (viewModel.parsedReceipt != nil || viewModel.canRetryParse)
    }

    private var draftIconName: String {
        viewModel.canRetryParse ? "arrow.clockwise" : "doc.text.magnifyingglass"
    }

    private var draftCaption: String {
        if viewModel.parsedReceipt != nil {
            return "已识别小票"
        }
        if viewModel.canRetryParse {
            return "解析失败，OCR 结果已保留"
        }
        return "待分账草稿"
    }

    private var draftTitle: String {
        if let merchantName = viewModel.parsedReceipt?.merchantName {
            return merchantName
        }
        if viewModel.canRetryParse {
            return "点按重试整理小票"
        }
        return "暂无待处理小票"
    }

    private func handleDraftTap() {
        guard isDraftActionable else { return }
        if viewModel.parsedReceipt != nil {
            showReview = true
        } else if viewModel.canRetryParse {
            Task {
                await viewModel.retryParse()
            }
        }
    }

    private func handleReceiptSaved() {
        viewModel.resetAfterReceiptSaved()
        selectedPhotoItem = nil
        showReview = false
        showManualEntry = false
        onReceiptSaved()
    }
}
