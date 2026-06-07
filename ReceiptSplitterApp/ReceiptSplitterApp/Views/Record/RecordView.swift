import SwiftUI

struct RecordView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Button(action: {}) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .frame(width: 96, height: 96)
                        .background(.tint)
                        .foregroundStyle(.white)
                        .clipShape(Circle())
                }
                Button("从相册上传", action: {})
                    .buttonStyle(.bordered)
                Button("手动录入账单", action: {})
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("记一笔")
        }
    }
}
