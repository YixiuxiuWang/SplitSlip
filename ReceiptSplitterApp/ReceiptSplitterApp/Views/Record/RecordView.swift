import SwiftUI

struct RecordView: View {
    @State private var viewModel = RecordViewModel()
    @State private var showManualEntry = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Spacer()

                CircularIconButton(systemName: "camera.fill", title: "拍照识别小票", action: {})

                HStack(spacing: 24) {
                    CircularIconButton(systemName: "photo.on.rectangle", title: "相册上传", action: {})
                    CircularIconButton(systemName: "square.and.pencil", title: "手动录入") {
                        showManualEntry = true
                    }
                }

                if viewModel.isProcessing {
                    ProgressView("识别中")
                        .padding(.top, 8)
                }

                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
            .navigationTitle("记一笔")
            .navigationDestination(isPresented: $showManualEntry) {
                ManualReceiptEntryView()
            }
        }
    }
}
