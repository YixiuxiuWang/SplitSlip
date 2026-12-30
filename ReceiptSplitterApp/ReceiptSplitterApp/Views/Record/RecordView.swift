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
    @State private var showManualEntry = false
    @State private var showReview = false
    @State private var showCamera = false
    @State private var showPhotoPicker = false
    @State private var showPhotoConflict = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var pendingSource: ReceiptSource = .photo
    @State private var showPendingRecurring = false
    @EnvironmentObject private var fishSession: FishManualSession
    @State private var showFishDrafts = false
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
                VStack(alignment: .leading, spacing: 30) {
                    // 英雄面板自带水平内缩，所以它不能吃外层的 24pt 边距；
                    // 用负边距抵掉，其余内容照旧。
                    header
                        .padding(.horizontal, -24)
                        .cardEntrance(0)

                    // 首屏内容不多，原来全堆在顶上、下面空掉快一半。
                    // 用两个 Spacer 把三个圆钮吊在剩余空间的中间，草稿卡沉到底部。
                    // 外面套 GeometryReader + minHeight 是为了让 Spacer 在
                    // ScrollView 里真的能撑开——内容变长时仍然照常滚动。
                    Spacer(minLength: 12)

                    VStack(spacing: 20) {
                        CircularIconButton(
                            systemName: "camera.fill",
                            title: "拍照识别",
                            subtitle: "拍摄小票并识别",
                            size: 152,
                            variant: .primary,
                            action: openCamera
                        )
                        .frame(maxWidth: .infinity)

                        HStack(spacing: 40) {
                            // 三个录入方式各一个色：靠颜色形成肌肉记忆。
                            // 主钮（拍照）保持主题绿——它是默认路径，不该跟另外两个平起平坐。
                            Button {
                                showPhotoPicker = true
                            } label: {
                                CircularIconLabel(
                                    systemName: "square.and.arrow.up",
                                    title: "上传",
                                    tint: Color(hex: AppTheme.alexHex)
                                )
                            }
                            .buttonStyle(.plain)
                            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)

                            CircularIconButton(
                                systemName: "plus",
                                title: "手动",
                                tint: Color(hex: AppTheme.benHex)
                            ) {
                                showManualEntry = true
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(!viewModel.canStartPhoto)

                    Spacer(minLength: 12)

                    Button(viewModel.desktopPhoto == nil ? "收取电脑小票" :
                            (needsNewPickup ? "重新收取电脑小票" : "继续校对电脑小票")) {
                        if viewModel.desktopPhoto == nil {
                            Task { await collectDesktop() }
                        } else if needsNewPickup {
                            confirmDesktopDiscard = true
                        } else {
                            showReview = true
                        }
                    }
                    .disabled(viewModel.isProcessing || viewModel.hasPhoneDraft)
                    if viewModel.desktopPhoto != nil && !viewModel.isProcessing {
                        discardDesktopButton
                    }
                    Button("核对鱼的手记") { showFishDrafts = true }
                        .disabled(viewModel.isProcessing || (viewModel.parsedReceipt != nil && viewModel.desktopPhoto == nil))
                        .sheet(isPresented: $showFishDrafts) {
                            FishManualPreview(ledger: ledgerViewModel)
                                .environmentObject(fishSession)
                        }
                    if fishSession.paired && fishSession.phase == .needsReview {
                        Text("同步还需核对，请打开「核对鱼的手记」查看。").font(.footnote)
                    }
                    if needsNewPickup {
                        Text("配对已变，请重新收取电脑小票。").font(.footnote)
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
                    statusContent
                    pendingRecurringEntry
                    draftEntry.cardEntrance(hasPendingRecurring ? 2 : 1)
                    recentlyRecorded
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 32)
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .appScreenBackground()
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
            .onAppear { fishSession.start(ledgerViewModel) }
            .onChange(of: pairingEpoch) { _, _ in
                fishSession.start(ledgerViewModel, renewed: true)
            }
            .task(id: autoPickup ? pairingEpoch : -1) {
                guard autoPickup, !showManualEntry, !showCamera, !showFishDrafts, !showReview,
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
        Button("放弃电脑小票预览", role: .destructive) { confirmDesktopDiscard = true }
            .confirmationDialog("放弃电脑小票的本机预览？", isPresented: $confirmDesktopDiscard, titleVisibility: .visible) {
                if needsNewPickup {
                    Button("放弃旧预览并重新收取", role: .destructive) {
                        viewModel.discardDesktopPreview()
                        Task { await collectDesktop() }
                    }
                }
                Button("只放弃预览", role: .destructive) { viewModel.discardDesktopPreview() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("不会记账，也不会删除电脑上的小票。")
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

    private var header: some View {
        HeroPanel {
            AdaptiveHStack(spacing: 8) {
                HeroPanelTitle(title: "记账", subtitle: "拍照、上传或手动录入")
                DarkCurrencyPicker(selection: Binding(
                    get: { viewModel.selectedCurrency },
                    set: { viewModel.selectedCurrency = $0 }
                ))
            }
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
                .foregroundStyle(Color(hex: AppTheme.warmHex))
            Text(advice)
                .font(.footnote)
                .foregroundStyle(AppTheme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appCard(cornerRadius: 20, padding: 16)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var processingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(AppTheme.primary)
                Text(viewModel.processingStatusText ?? "处理中…")
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(.opacity)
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
        .appCard(cornerRadius: Radius.compact, padding: 16)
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
            VStack(alignment: .leading, spacing: Space.md) {
                Text("刚记的")
                    .font(.fieldLabel)
                    .tracking(0.5)
                    .foregroundStyle(AppTheme.muted)

                VStack(spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { index, receipt in
                        NavigationLink {
                            ReceiptDetailView(receipt: receipt, viewModel: ledgerViewModel)
                        } label: {
                            ReceiptRowLabel(receipt: receipt, showsCard: false)
                        }
                        .buttonStyle(RowButtonStyle())

                        if index < recent.count - 1 {
                            Divider()
                                .overlay(AppTheme.lineSoft)
                                .padding(.leading, Space.lg + 42 + Space.lg)
                        }
                    }
                }
                .appCard(cornerRadius: Radius.card, padding: 0)
            }
            .cardEntrance(hasPendingRecurring ? 3 : 2)
        }
    }

    @ViewBuilder
    private var pendingRecurringEntry: some View {
        let pendingCount = ledgerViewModel.pendingRecurringAmountEntries.count
        if pendingCount > 0 {
            Button {
                showPendingRecurring = true
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(AppTheme.chipTint)
                            .frame(width: 42, height: 42)
                        Image(systemName: "calendar.badge.clock")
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
                .appCard(cornerRadius: Radius.compact, padding: 16)
            }
            .buttonStyle(CardButtonStyle())
            .cardEntrance(1)
        }
    }

    private var draftEntry: some View {
        Button(action: handleDraftTap) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(AppTheme.chipTint)
                        .frame(width: 42, height: 42)
                    Image(systemName: draftIconName)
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
            .appCard(cornerRadius: Radius.compact, padding: 16)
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
