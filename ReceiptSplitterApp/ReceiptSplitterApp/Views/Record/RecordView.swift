import SwiftUI
import PhotosUI
import ReceiptSplitterCore
import UIKit

struct RecordView: View {
    let ledgerViewModel: LedgerViewModel
    let defaultCurrency: Currency
    let onReceiptSaved: () -> Void

    @State private var viewModel: RecordViewModel
    @State private var showManualEntry = false
    @State private var showReview = false
    @State private var showCamera = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var pendingSource: ReceiptSource = .photo

    init(ledgerViewModel: LedgerViewModel, defaultCurrency: Currency, onReceiptSaved: @escaping () -> Void) {
        self.ledgerViewModel = ledgerViewModel
        self.defaultCurrency = defaultCurrency
        self.onReceiptSaved = onReceiptSaved
        _viewModel = State(initialValue: RecordViewModel(selectedCurrency: defaultCurrency))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    header

                    VStack(spacing: 20) {
                        CircularIconButton(
                            systemName: "camera.fill",
                            title: "拍照识别",
                            subtitle: "本机 OCR 后再整理文本",
                            size: 152,
                            variant: .primary,
                            action: openCamera
                        )
                        .frame(maxWidth: .infinity)

                        HStack(spacing: 40) {
                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                CircularIconLabel(systemName: "square.and.arrow.up", title: "上传")
                            }
                            .buttonStyle(.plain)

                            CircularIconButton(systemName: "plus", title: "手动") {
                                showManualEntry = true
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    statusContent
                    draftEntry
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }
            .appScreenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showManualEntry) {
                ManualReceiptEntryView(ledgerViewModel: ledgerViewModel, defaultCurrency: defaultCurrency, onReceiptSaved: handleReceiptSaved)
            }
            .navigationDestination(isPresented: $showReview) {
                if let parsedReceipt = viewModel.parsedReceipt {
                    ReceiptReviewView(
                        viewModel: ReceiptReviewViewModel(parsedReceipt: parsedReceipt),
                        ledgerViewModel: ledgerViewModel,
                        source: pendingSource,
                        debugOCRLayout: viewModel.lastOCRLayout,
                        onReceiptSaved: handleReceiptSaved
                    )
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraCaptureView { image in
                    Task {
                        pendingSource = .photo
                        await viewModel.process(image: image)
                    }
                }
                .ignoresSafeArea()
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                loadPhoto(newItem)
            }
            .onChange(of: viewModel.parsedReceipt) { _, newReceipt in
                showReview = newReceipt != nil
            }
            .onChange(of: defaultCurrency) { _, newCurrency in
                guard viewModel.parsedReceipt == nil, !viewModel.isProcessing else { return }
                viewModel.selectedCurrency = newCurrency
            }
        }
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
        pendingSource = .upload

        Task {
            do {
                let data = try await item.loadTransferable(type: Data.self)
                await viewModel.process(imageData: data)
            } catch {
                await viewModel.process(imageData: nil)
            }
            selectedPhotoItem = nil
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text("记账")
                    .font(.largeTitle.weight(.bold))
                Text("拍照、上传或手动录入")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.muted)
            }
            Spacer()
            CurrencySegmentedControl(selection: Binding(
                get: { viewModel.selectedCurrency },
                set: { viewModel.selectedCurrency = $0 }
            ))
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
        }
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
        .appCard(cornerRadius: 20, padding: 16)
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
                        .font(.caption.weight(.semibold))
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
            .appCard(cornerRadius: 22, padding: 16)
        }
        .buttonStyle(.plain)
        .disabled(!isDraftActionable)
    }

    private var isDraftActionable: Bool {
        viewModel.parsedReceipt != nil || viewModel.canRetryParse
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
            return "点按重试 DeepSeek 解析"
        }
        return "暂无待处理小票"
    }

    private func handleDraftTap() {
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
