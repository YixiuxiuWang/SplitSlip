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
    ///
    /// 次钮曾经用身份色 16% 透明铺在页面底上，圆面跟底色只差约 1.09:1，
    /// 圆形本身读不出来。R23 的结论是：一张表面之所以像物件，首先是因为它
    /// 比身后的东西亮。所以次钮改走跟卡面同一套光（上亮下暗的浅渐变），
    /// 身份色留给图标，不靠把圆面加深去抢主钮。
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
                colors: [AppTheme.surface, AppTheme.surfaceTint],
                startPoint: .top,
                endPoint: .bottom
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
                .foregroundStyle(tint ?? variant.iconColor)
                .background(variant.fill)
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(rimGradient, lineWidth: variant == .primary ? 1 : 0.5)
                }
                .shadow(color: AppTheme.ink.opacity(variant == .primary ? 0.12 : 0.06), radius: variant == .primary ? 4 : 3, x: 0, y: variant == .primary ? 2 : 1)
                .shadow(color: AppTheme.ink.opacity(variant == .primary ? 0.14 : 0.08), radius: variant == .primary ? 20 : 12, x: 0, y: variant == .primary ? 12 : 6)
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

    /// 主钮内侧浅白描边；次钮跟卡面同一套顶边高光 + 底边发丝，把圆从底色里咬出来。
    private var rimGradient: LinearGradient {
        switch variant {
        case .primary:
            LinearGradient(
                colors: [.white.opacity(0.18), .white.opacity(0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .secondary:
            LinearGradient(
                colors: [.white.opacity(0.75), AppTheme.line.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}
