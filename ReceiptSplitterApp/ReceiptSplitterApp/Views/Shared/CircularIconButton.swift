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

    /// 圆钮的填充。
    ///
    /// 主钮原来是一整块死平的实色圆盘，直径快 200pt，平铺开来很没质感；
    /// 现在给一道同色系的斜向渐变，还是一个色相，只是有了体积。
    /// 次钮原来是白底 + 一圈发丝描边，在同样是白色的卡片背景上几乎看不出是个按钮，
    /// 改成淡青填充——有存在感，又不至于抢主钮。
    var fill: LinearGradient {
        switch self {
        case .primary:
            LinearGradient(
                colors: [Color(hex: "#6B9184"), Color(hex: "#4E7A6B")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .secondary:
            LinearGradient(
                colors: [AppTheme.chipTint, AppTheme.surfaceTint],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

struct CircularIconButton: View {
    let systemName: String
    let title: String
    var subtitle: String?
    var size: CGFloat = 94
    var variant: CircularIconButtonVariant = .secondary
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CircularIconLabel(
                systemName: systemName,
                title: title,
                subtitle: subtitle,
                size: size,
                variant: variant,
                tint: tint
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
    /// 次钮的色。三个录入方式（拍照/上传/手动）各给一个色，
    /// 靠颜色形成肌肉记忆——跟设置页六个 section 一个道理。
    /// 不给就走 variant 的默认色。
    var tint: Color?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.26, weight: .semibold))
                .frame(width: size, height: size)
                .background(tint.map { AnyShapeStyle($0.opacity(0.16)) } ?? AnyShapeStyle(variant.fill))
                .foregroundStyle(tint ?? variant.iconColor)
                .clipShape(Circle())
                .overlay {
                    // 内侧一道浅白描边：让圆钮在浅背景上有个干净的边，
                    // 比外描边更含蓄，也不会跟阴影打架。
                    Circle().strokeBorder(.white.opacity(variant == .primary ? 0.18 : 0.6), lineWidth: 1)
                }
                // 同样换成两层：近处咬边，远处托底。
                .shadow(color: AppTheme.ink.opacity(variant == .primary ? 0.12 : 0.05), radius: 4, x: 0, y: 2)
                .shadow(color: AppTheme.ink.opacity(variant == .primary ? 0.14 : 0.06), radius: 20, x: 0, y: 12)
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
