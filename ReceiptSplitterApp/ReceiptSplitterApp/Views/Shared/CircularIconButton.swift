import SwiftUI

struct CircularIconButton: View {
    let systemName: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemName)
                    .font(.system(size: 30, weight: .semibold))
                    .frame(width: 84, height: 84)
                    .background(.tint)
                    .foregroundStyle(.white)
                    .clipShape(Circle())
                Text(title)
                    .font(.headline)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
