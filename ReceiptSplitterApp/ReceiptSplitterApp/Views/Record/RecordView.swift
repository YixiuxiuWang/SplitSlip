import SwiftUI

struct RecordView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                CircularIconButton(systemName: "camera.fill", title: "拍照识别小票", action: {})
                HStack(spacing: 24) {
                    CircularIconButton(systemName: "photo.on.rectangle", title: "相册上传", action: {})
                    CircularIconButton(systemName: "square.and.pencil", title: "手动录入", action: {})
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
            .navigationTitle("记一笔")
        }
    }
}
