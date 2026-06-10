import SwiftUI

enum CircularIconButtonVariant {
    case primary
    case secondary

    var iconColor: Color {
        switch self {
        case .primary:
            .white
        case .secondary:
            AppTheme.primary
        }
    }

    var fillColor: Color {
        switch self {
        case .primary:
            AppTheme.primary
        case .secondary:
            AppTheme.surface
        }
    }
}

struct CircularIconButton: View {
    let systemName: String
    let title: String
    var subtitle: String?
    var size: CGFloat = 94
    var variant: CircularIconButtonVariant = .secondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CircularIconLabel(
                systemName: systemName,
                title: title,
                subtitle: subtitle,
                size: size,
                variant: variant
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct CircularIconLabel: View {
    let systemName: String
    let title: String
    var subtitle: String?
    var size: CGFloat = 94
    var variant: CircularIconButtonVariant = .secondary

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.26, weight: .semibold))
                .frame(width: size, height: size)
                .background(variant.fillColor)
                .foregroundStyle(variant.iconColor)
                .clipShape(Circle())
                .overlay {
                    Circle().stroke(AppTheme.line, lineWidth: variant == .secondary ? 1 : 0)
                }
                .shadow(color: AppTheme.ink.opacity(variant == .primary ? 0.10 : 0.05), radius: 24, x: 0, y: 14)
            Text(title)
                .font(.headline)
                .foregroundStyle(AppTheme.ink)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
