import ReceiptSplitterCore
import SwiftUI
import UIKit

enum AppTheme {
    static let inkHex = "#17221F"
    static let mutedHex = "#66736E"
    static let quietHex = "#98A7A2"
    /// 页面底色。**刻意比卡面暗一档**——原来是 `#F8FBFA`，跟纯白卡面只差 3% 明度，
    /// 卡片只能靠一条发丝和微弱阴影「暗示」自己是个物件，而不是真的浮在什么上面。
    /// 图和底分不开是「prototype 感」最硬的来源：真实界面里，
    /// 一张卡之所以看着像卡，首先是因为它比身后的东西亮。
    static let backgroundHex = "#E8F0EC"
    static let surfaceHex = "#FFFFFF"
    static let surfaceTintHex = "#F4F8F6"
    static let lineHex = "#D6E4DF"
    static let lineSoftHex = "#E4EEE9"
    static let chipTintHex = "#DEF2F1"

    static let primaryHex = "#5B7F75"
    static let selfHex = "#4AC7A1"
    static let alexHex = "#5C96B1"
    static let miaHex = "#D88090"
    static let benHex = "#947D99"
    static let warmHex = "#D89161"
    static let stoneHex = "#8A9278"
    static let negativeHex = "#DD4E70"

    /// 给成员分色用的一组色。
    ///
    /// 和下面的商品色板同理，刻意**不含 `negativeHex`**：那个红是「欠款/超支」的语义色，
    /// 拿它当某个人的代表色，在分账矩阵和欠款列表里就分不清「这是他的标志」还是
    /// 「这笔有问题」。第六位用 `stoneHex`，是这套色板里唯一的黄绿区间（78°），
    /// 和现有五色都拉得开。
    static let personColorPalette = [
        selfHex,
        alexHex,
        miaHex,
        benHex,
        warmHex,
        stoneHex
    ]

    /// 给商品分色用的一组色。
    ///
    /// 刻意**不含 `negativeHex`**：那个红色在这套 UI 里是「欠款/超支」的语义色，
    /// 拿它去染一根牛肉的条子，会读成「这个有问题」。
    static let pantryPalette = [
        primaryHex,
        selfHex,
        alexHex,
        miaHex,
        benHex,
        warmHex
    ]

    /// 按名字稳定地分配一个颜色。
    ///
    /// **必须用自己写的哈希**：Swift 的 `hashValue` 每个进程随机加盐，
    /// 拿它做索引的话，同一样东西每次启动都会换颜色。
    /// 这里用 FNV-1a，纯函数，跨启动、跨设备都是同一个结果。
    static func pantryColor(for key: String) -> Color {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        let hex = pantryPalette[Int(hash % UInt64(pantryPalette.count))]
        return Color(hex: hex)
    }

    static let ink = Color(lightHex: inkHex, darkHex: "#E7F0EC")
    static let muted = Color(lightHex: mutedHex, darkHex: "#9AAAA4")
    static let quiet = Color(lightHex: quietHex, darkHex: "#69786F")
    static let background = Color(lightHex: backgroundHex, darkHex: "#101614")
    static let surface = Color(lightHex: surfaceHex, darkHex: "#1B2320")
    static let surfaceTint = Color(lightHex: surfaceTintHex, darkHex: "#232D29")
    static let line = Color(lightHex: lineHex, darkHex: "#33413B")
    static let lineSoft = Color(lightHex: lineSoftHex, darkHex: "#2B3631")
    static let chipTint = Color(lightHex: chipTintHex, darkHex: "#1F332E")
    static let primary = Color(lightHex: primaryHex, darkHex: "#83AC9F")
    static let negative = Color(lightHex: negativeHex, darkHex: "#E97089")

    /// Card shadow fades out in dark mode where the stroke carries the depth cue.
    static let cardShadow = Color(lightHex: inkHex, darkHex: "#000000", lightAlpha: 0.05, darkAlpha: 0.0)

    /// 有符号金额的语义色：绿=别人欠我、红=我欠别人、**灰=已结清**。
    /// 零以前跟着正数走绿色，于是「已结清 $0.00」看起来像「有人欠我钱」——
    /// 零既不是收也不是付，必须是中性色。`AmountFormatter.signed` 对零也不带
    /// 符号，两边保持一致。
    static func amountColor(minorUnits: Int) -> Color {
        if minorUnits > 0 { return primary }
        if minorUnits < 0 { return negative }
        return muted
    }
}

/// Signed money presentation shared across balance and activity rows so the
/// "+/-" convention stays identical everywhere: "+12.00" / "-12.00" / "0.00".
enum AmountFormatter {
    static func signed(_ minorUnits: Int, currency: Currency) -> String {
        let magnitude = Money(minorUnits: abs(minorUnits), currency: currency).displayString
        if minorUnits > 0 { return "+\(magnitude)" }
        if minorUnits < 0 { return "-\(magnitude)" }
        return magnitude
    }
}

/// 给人看的日期。locale / style 跟账本页钉死的那套一致（`zh_Hans_US` + medium），
/// 避免某一页跟着系统 locale 跑成 "Jan 16, 2025"。
///
/// 时区跟账本页不同：收据日期按 UTC 午夜存，那边必须用 UTC；定期账单的
/// occurrence 是当地正午，要用当前时区才能对上「每月 15 日」。
enum AppDateFormat {
    static let locale = Locale(identifier: "zh_Hans_US")

    static func civilDay(_ date: Date) -> String {
        localMedium.string(from: date)
    }

    /// 只有月日，不带年。结局浮层「8月28日 买的」这种 caption 用——
    /// `civilDay` 的 medium 会带上年份，挤在副标题里太长。
    static func monthDay(_ date: Date) -> String {
        localMonthDay.string(from: date)
    }

    private static let localMedium: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = locale
        formatter.timeZone = .current
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    private static let localMonthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = locale
        formatter.timeZone = .current
        formatter.dateFormat = "M月d日"
        return formatter
    }()
}

/// 无障碍字号下自动从「并排」改为「上下堆叠」的容器，用于页头这类
/// 「标题 + 右侧控件」的行。
///
/// 起因：录入页在 AX3 字号下，右侧的货币切换会把标题挤成**一列竖排单字**，
/// 统计页则是整行横向溢出、标题被切掉。并排布局在超大字号下没有可行解，
/// 只能换轴。用 `AnyLayout` 切换而不是 if/else 两套子树，转场时子视图身份
/// 不变，动画和焦点都不会跳。
///
/// 用法：让需要占满剩余宽度的那个子视图自己加
/// `.frame(maxWidth: .infinity, alignment: .leading)`，不要塞 `Spacer()`
/// ——竖排时 Spacer 会把内容顶开。
struct AdaptiveHStack<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var spacing: CGFloat = 12
    /// 并排时的纵向对齐。默认贴顶（页头那种「标题 + 控件」的行）；项目行这类
    /// 「图标 + 两行文字 + 金额」的要 `.center`，贴顶会把图标和金额吊到最上面。
    var alignment: VerticalAlignment = .top
    @ViewBuilder var content: Content

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout {
            content
        }
    }
}

/// 应用统一的胶囊分段控件。系统的 `.pickerStyle(.segmented)` 在这套深色主题里
/// 是一块灰色异物——统计页把它和货币切换并排放，两个分段控件却是两套视觉语言。
/// 所有分段选择都走这个组件，别再直接用系统样式。
struct PillSegmentedControl<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    /// 固定段宽（货币这种等宽缩写用）；nil 则按文字宽度自适应（中文标签用）。
    var fixedSegmentWidth: CGFloat?

    @Namespace private var pillNamespace
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var segmentHeight: CGFloat = 30
    @ScaledMetric(relativeTo: .caption) private var flexibleHorizontalPadding: CGFloat = 16

    var body: some View {
        // 无障碍字号下所有段改成等分填充：段宽和内边距都是 @ScaledMetric，AX5 下
        // 光 USD/RMB 两段就要 350pt 开外——比 iPhone 上的卡片还宽，会把整页顶穿，
        // 标题和别的卡片跟着一起被裁。等分填充保住了「每段一样宽」的原意，又能跟着
        // 可用宽度缩；内边距这时换成不缩放的小值，否则光 padding 就撑满了。
        let fills = dynamicTypeSize.isAccessibilitySize
        return HStack(spacing: 4) {
            ForEach(values, id: \.self) { value in
                Button {
                    // Animated so every `.contentTransition(.numericText())`
                    // downstream (balances, hero net, stats) actually rolls.
                    withAnimation(.snappy(duration: 0.3)) {
                        selection = value
                    }
                } label: {
                    Text(title(value))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(selection == value ? .white : AppTheme.muted)
                        // 兜底：标签再长也是把字缩小，而不是把控件顶出容器。
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: fills ? nil : fixedSegmentWidth)
                        .padding(.horizontal, fills ? 8 : (fixedSegmentWidth == nil ? flexibleHorizontalPadding : 0))
                        .frame(maxWidth: fills ? .infinity : nil)
                        .frame(height: segmentHeight)
                        .background {
                            // Shared geometry so the pill slides between
                            // segments instead of blinking.
                            if selection == value {
                                Capsule()
                                    .fill(AppTheme.primary)
                                    .matchedGeometryEffect(id: "segment-pill", in: pillNamespace)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityValue(selection == value ? "已选择" : "")
            }
        }
        .padding(3)
        .background(AppTheme.chipTint)
        .clipShape(Capsule())
        .overlay {
            Capsule().stroke(AppTheme.line, lineWidth: 1)
        }
    }
}

struct CurrencySegmentedControl: View {
    @Binding var selection: Currency
    @ScaledMetric(relativeTo: .caption) private var segmentWidth: CGFloat = 54

    var body: some View {
        PillSegmentedControl(
            values: Currency.allCases,
            selection: $selection,
            title: \.rawValue,
            fixedSegmentWidth: segmentWidth
        )
    }
}

/// Circular monogram avatar with a soft gradient ring in the person's theme
/// color. Shared by the ledger list, settlement rows, and detail headers so the
/// person's identity looks the same everywhere.
struct PersonAvatar: View {
    let name: String
    let colorHex: String
    var size: CGFloat = 52

    var body: some View {
        let base = Color(hex: colorHex)
        // 原来是「角向渐变外环 + 内圈线性渐变 + 彩色外发光」三层。
        // 外环那圈亮暗交替加上一圈同色光晕，是 2015 年前后的拟物味道，
        // 在这套扁平卡片里显得脏。现在只留一层柔和的线性渐变（保住立体感），
        // 加一道内白描边把边缘咬干净，阴影换成很轻的中性色。
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [base.opacity(0.96), base.opacity(0.74)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1)
                }
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .shadow(color: AppTheme.ink.opacity(0.12), radius: size * 0.09, x: 0, y: 2)
    }
}

/// Press feedback for tappable cards: a subtle scale + dim on touch so cards
/// feel physical instead of flat. Apply in place of `.buttonStyle(.plain)`.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// 合并列表里单行的按下态。
///
/// `CardButtonStyle` 是整卡缩放，用在合并卡的某一行上会看起来像那一行要飞出去。
/// 行级反馈用底色高亮更合适——范围就是这一行，也不会推动周围的布局。
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? AppTheme.surfaceTint : .clear)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// 按开关决定要不要套卡片外壳。
struct OptionalCard: ViewModifier {
    let enabled: Bool
    var cornerRadius: CGFloat = 24

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.appCard(cornerRadius: cornerRadius, padding: Space.lg)
        } else {
            content
        }
    }
}

/// Friendly empty-state block: a themed icon in a soft gradient disc above a
/// title and one-line hint. Replaces the plain system `ContentUnavailableView`
/// so empty screens still feel designed.
struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    /// 跟着所在页的语义色走。不给就用主题绿。
    /// 空态原来通篇一个绿，跟它所在的那张卡/那一页毫无关系；
    /// 带上色之后，「统计页的空态」和「冰箱的空态」一眼就分得出。
    var tint: Color = AppTheme.primary
    @State private var isFloating = false

    var body: some View {
        VStack(spacing: Space.md) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.18), tint.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 78, height: 78)
                    .overlay { Circle().strokeBorder(tint.opacity(0.18), lineWidth: 1) }
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .offset(y: isFloating ? -4 : 3)
            .animation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true), value: isFloating)
            .onAppear { isFloating = true }
            Text(title)
                .font(.rowTitle)
            Text(message)
                .font(.supporting)
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}

struct AppCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            // 卡面给一道极轻的垂直渐变，再在顶边描一条白色高光。
            //
            // 纯色填充是「prototype 感」最大的来源之一：现实里任何一个表面都有
            // 光的方向，纯平的白块读起来像占位图。这里的渐变只有几个色阶，
            // 单看几乎察觉不到，但一叠卡片排下来就有了体积。
            .background {
                LinearGradient(
                    colors: [AppTheme.surface, AppTheme.surfaceTint],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.7), AppTheme.line.opacity(0.5)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            // 两层阴影：近的一层收得很紧，负责把卡片边缘从背景里咬出来；
            // 远的一层柔和托底，给层次。
            // 原来只有一层 radius 22 的大阴影，边缘化得没有形，
            // 一堆卡片叠在一起就是一片灰蒙蒙。
            .shadow(color: AppTheme.cardShadow, radius: 3, x: 0, y: 1)
            .shadow(color: AppTheme.cardShadow, radius: 16, x: 0, y: 8)
    }
}

struct AppScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(AppBackground())
            .foregroundStyle(AppTheme.ink)
    }
}

/// Soft, low-opacity theme-color wave bands framing the top and bottom of every
/// screen, each offset in phase so they weave together. Smaller bands top and
/// bottom keep the middle calm. Purely decorative depth under the content cards.
struct AppBackground: View {
    private struct Wave {
        let color: Color
        let baseline: CGFloat
        let amplitude: CGFloat
        let phase: CGFloat
        let opacity: Double
    }

    // Drawn back-to-front: earlier entries sit behind later ones.
    private let topWaves: [Wave] = [
        Wave(color: Color(hex: AppTheme.alexHex), baseline: 0.165, amplitude: 0.036, phase: 0.20, opacity: 0.09),
        Wave(color: Color(hex: AppTheme.selfHex), baseline: 0.11, amplitude: 0.040, phase: 0.60, opacity: 0.10)
    ]
    private let bottomWaves: [Wave] = [
        Wave(color: Color(hex: AppTheme.warmHex), baseline: 0.16, amplitude: 0.034, phase: 0.30, opacity: 0.075),
        Wave(color: Color(hex: AppTheme.miaHex), baseline: 0.115, amplitude: 0.038, phase: 0.70, opacity: 0.085)
    ]

    var body: some View {
        ZStack {
            AppTheme.background
            ForEach(0..<topWaves.count, id: \.self) { index in
                let wave = topWaves[index]
                WaveBand(edge: .top, baselineRatio: wave.baseline, amplitudeRatio: wave.amplitude, phase: wave.phase)
                    .fill(wave.color.opacity(wave.opacity))
            }
            ForEach(0..<bottomWaves.count, id: \.self) { index in
                let wave = bottomWaves[index]
                WaveBand(edge: .bottom, baselineRatio: wave.baseline, amplitudeRatio: wave.amplitude, phase: wave.phase)
                    .fill(wave.color.opacity(wave.opacity))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// A band filling from one edge (top or bottom) to a single gentle sine curve.
private struct WaveBand: Shape {
    enum Edge { case top, bottom }

    var edge: Edge
    var baselineRatio: CGFloat
    var amplitudeRatio: CGFloat
    var phase: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let amplitude = rect.height * amplitudeRatio
        let steps = 48
        let baseline = edge == .top ? rect.height * baselineRatio : rect.height * (1 - baselineRatio)
        let edgeY: CGFloat = edge == .top ? 0 : rect.height
        path.move(to: CGPoint(x: 0, y: edgeY))
        path.addLine(to: CGPoint(x: 0, y: baseline))
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let x = rect.width * t
            let y = baseline + sin((t + phase) * 2 * .pi) * amplitude
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: rect.width, y: edgeY))
        path.closeSubpath()
        return path
    }
}

extension View {
    func appCard(cornerRadius: CGFloat = 24, padding: CGFloat = 18) -> some View {
        modifier(AppCardModifier(cornerRadius: cornerRadius, padding: padding))
    }

    func appScreenBackground() -> some View {
        modifier(AppScreenBackground())
    }

    /// Reserves space above the floating glass tab bar on pushed screens.
    /// The TabView's `safeAreaInset` only reaches the four tab roots — SwiftUI
    /// drops the extra safe area inside navigation destinations — so every
    /// pushed scroll screen needs to claim the clearance itself.
    func glassTabBarClearance() -> some View {
        safeAreaPadding(.bottom, 84)
    }

    /// RootTabView 给整棵子树的环境，只含环境不含布局。
    /// 快照必须套同一套：裸 NavigationStack 会落到系统蓝，既报假阳性，也看不见真的 tint 回归。
    func appRootEnvironment() -> some View {
        tint(AppTheme.primary)
    }

    /// Subtle fade-and-settle as rows enter or leave the viewport — the quiet
    /// "alive" feel of modern iOS lists, without attention-grabbing motion.
    func scrollEntrance() -> some View {
        scrollTransition(axis: .vertical) { content, phase in
            content
                .opacity(phase.isIdentity ? 1 : 0.55)
                .scaleEffect(phase.isIdentity ? 1 : 0.96)
        }
    }
}

extension Color {
    init(hex: String) {
        let components = Self.rgbComponents(fromHex: hex)
        self.init(red: components.red, green: components.green, blue: components.blue)
    }

    /// Resolves to a different color per interface style so the theme adapts to dark mode.
    init(lightHex: String, darkHex: String, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { traitCollection in
            let hex = traitCollection.userInterfaceStyle == .dark ? darkHex : lightHex
            let alpha = traitCollection.userInterfaceStyle == .dark ? darkAlpha : lightAlpha
            let components = Self.rgbComponents(fromHex: hex)
            return UIColor(red: components.red, green: components.green, blue: components.blue, alpha: alpha)
        })
    }

    private static func rgbComponents(fromHex hex: String) -> (red: Double, green: Double, blue: Double) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var int: UInt64 = 0
        Scanner(string: value).scanHexInt64(&int)
        return (
            red: Double((int >> 16) & 0xff) / 255,
            green: Double((int >> 8) & 0xff) / 255,
            blue: Double(int & 0xff) / 255
        )
    }
}

// MARK: - 深色英雄面板

extension AppTheme {
    /// 英雄面板的深色底。四个 tab 页头共用同一块颜色，整个 app 才是一件东西。
    static let heroTop = Color(hex: "#22423A")
    static let heroBottom = Color(hex: "#325B4C")
    /// 深底上的前景色。
    static let onHero = Color.white
    static let onHeroMuted = Color.white.opacity(0.62)
}

/// 每一页顶部的深色面板：装标题、页级控件，以及这一页最重要的那个数。
///
/// 抽成共用组件而不是各页抄一遍——圆角、内外边距、渐变、投影全在这里定，
/// 以后调强度只改一处。四个 tab 用同一块深色，app 才像一件东西而不是
/// 「账本页特殊」。
struct HeroPanel<Content: View>: View {
    var spacing: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(
                colors: [AppTheme.heroTop, AppTheme.heroBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .shadow(color: AppTheme.heroTop.opacity(0.16), radius: 14, x: 0, y: 8)
        }
        // 左右内缩做成悬浮卡，而不是满幅出血。出血到状态栏更狠，但状态栏文字
        // 是跟随系统亮暗的深色，压在深绿上就看不清了；单独反转某一页的状态栏
        // 得下沉 UIKit，不值当。四角全圆 + 内缩，读起来是刻意的。
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }
}

/// 英雄面板里的标题块。
struct HeroPanelTitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(AppTheme.onHero)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(AppTheme.onHeroMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 英雄面板里的圆形操作钮。
struct HeroCircleButton: View {
    let icon: String
    let label: String
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .frame(width: 48, height: 48)
                .background(filled ? AnyShapeStyle(Color.white.opacity(0.92)) : AnyShapeStyle(Color.white.opacity(0.13)))
                .foregroundStyle(filled ? AppTheme.heroTop : Color.white.opacity(0.92))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// 深色面板上的分段控件。
///
/// `PillSegmentedControl` 那套是给浅色底做的（淡青槽 + 深绿滑块），
/// 压在深林绿面板上会糊成一片。这里是同一个形状语言的深色版：
/// 半透明白槽 + 纯白滑块，选中项用面板底色的字。
struct DarkSegmentedControl<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var segmentWidth: CGFloat?

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(values, id: \.self) { value in
                segment(for: value)
            }
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(0.12)))
    }

    // 拆成独立方法：整段写在 body 里编译器类型检查会超时。
    private func segment(for value: Value) -> some View {
        let isSelected = selection == value
        let textColor: Color = isSelected ? AppTheme.heroTop : .white.opacity(0.75)

        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                selection = value
            }
        } label: {
            Text(title(value))
                .font(.caption.weight(.semibold))
                .foregroundStyle(textColor)
                .frame(width: segmentWidth, height: 28)
                .padding(.horizontal, segmentWidth == nil ? 14 : 0)
                .background { pill(isSelected: isSelected) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title(value))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder
    private func pill(isSelected: Bool) -> some View {
        if isSelected {
            Capsule()
                .fill(.white)
                .matchedGeometryEffect(id: "darkSegment", in: namespace)
        }
    }
}

/// 深色面板上的货币切换（`DarkSegmentedControl` 的薄封装，等宽段）。
struct DarkCurrencyPicker: View {
    @Binding var selection: Currency

    var body: some View {
        DarkSegmentedControl(
            values: Currency.allCases,
            selection: $selection,
            title: { $0.rawValue },
            segmentWidth: 58
        )
    }
}

extension AppTheme {
    /// 每个消费分类一个颜色。
    ///
    /// 配合 `ReceiptCategory.symbolName`（已经是 SF Symbol 而不是 emoji——
    /// 那个决定的理由写在它自己的注释里：能跟着 tint、深色模式、动态字号走）。
    /// 图标只给了**形状**上的区分，再补一层颜色，列表扫起来快得多。
    ///
    /// 取值全部来自既有调色板，不引入新色相——整个 app 的颜色数量是有预算的。
    static func categoryColor(_ category: ReceiptCategory?) -> Color {
        switch category {
        case .dining: Color(hex: warmHex)        // 暖橙，吃的
        case .groceries: Color(hex: selfHex)     // 青绿，买菜
        case .transport: Color(hex: alexHex)     // 蓝，出行
        case .entertainment: Color(hex: benHex)  // 紫，娱乐
        case .home: Color(hex: primaryHex)       // 主题绿，居家
        case .health: Color(hex: miaHex)         // 玫红，健康
        case .other, .none: AppTheme.quiet       // 没分类的保持中性，别硬给个色
        }
    }
}

// MARK: - 排版与间距尺度

/// 语义化的字体档位。
///
/// 之前每个组件都在自己现编字号：光统计页那张小卡里就有五种处理
/// （`.caption.semibold` / 40pt rounded / `.subheadline.semibold` / `.caption` / …），
/// 彼此没有关系。组件看着「不成熟」多半就是这个——不是哪一处丑，
/// 是**没有尺度**，凑在一起就散。
///
/// 金额一律 `design: .rounded` + 等宽数字：数位对齐、跳动时不左右晃。
extension Font {
    /// 一屏一个的主数字（净额、本周花费）。
    static let metricDisplay = Font.system(size: 40, weight: .bold, design: .rounded).monospacedDigit()
    /// 卡片里的次级数字。
    static let metricLarge = Font.system(size: 22, weight: .bold, design: .rounded).monospacedDigit()
    /// 行内数字（列表金额、统计条目）。
    static let metricSmall = Font.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit()
    /// 卡片标题。
    static let cardTitle = Font.system(.title3, design: .default).weight(.bold)
    /// 行标题。
    static let rowTitle = Font.system(.subheadline).weight(.semibold)
    /// 数字上方那种小标签，带字距。
    static let fieldLabel = Font.system(.caption).weight(.semibold)
    /// 说明文字。
    static let supporting = Font.system(.caption)
}

/// 展示级数字的排版：负字距 + 等宽。
///
/// 大号数字用默认字距会显得松散——字号越大，字母间的空隙在视觉上放得越开。
/// 收紧字距是「排过版」和「摆上去」最直接的区别之一。
struct DisplayNumber: ViewModifier {
    var size: CGFloat = 40
    var tracking: CGFloat = -1.2

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .tracking(tracking)
    }
}

extension View {
    /// 一屏一个的主数字。
    func displayNumber(size: CGFloat = 40) -> some View {
        modifier(DisplayNumber(size: size))
    }
}

/// 间距尺度。不再出现 14 / 18 / 3 / 22 这种随手数。
enum Space {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 28
}

/// 一条用发丝分隔线均分的指标带。
///
/// 卡片底部那排附属数字，原来是「左边一个 + Spacer + 右边竖排两个」，
/// 三个数各自为政、没有对齐关系，看着就散。均分 + 分隔线之后它们成了一组，
/// 而且立刻能看出「这几个是同一层级的附属信息」。
struct MetricStrip: View {
    struct Item: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        var tint: Color?

        init(label: String, value: String, tint: Color? = nil) {
            self.label = label
            self.value = value
            self.tint = tint
        }
    }

    let items: [Item]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(item.label)
                        .font(.supporting)
                        .foregroundStyle(AppTheme.muted)
                    Text(item.value)
                        .font(.metricSmall)
                        .foregroundStyle(item.tint ?? AppTheme.ink)
                        // 切窗口、切货币时这几个数都会变。主数字早就有过渡了，
                        // 附属数字硬跳会显得它们是另一套东西。
                        .contentTransition(.numericText())
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if index < items.count - 1 {
                    Rectangle()
                        .fill(AppTheme.line)
                        .frame(width: 1, height: 26)
                        .padding(.trailing, Space.md)
                }
            }
        }
    }
}

/// 卡片头：色块图标 + 标题 + 右侧附注。
///
/// 之前卡片标题就是一行光秃秃的 `Text`，一叠白卡排下来毫无区分。
/// 加一个带色的图标块之后，每张卡有了身份——而且**颜色是搭在主题绿上的**，
/// 不是取代它：底色、控件、按钮仍然是那身绿，各卡的色只落在这一个图标上，
/// 像给同一套西装配不同的口袋巾。
struct CardHeader<Trailing: View>: View {
    let icon: String
    let title: String
    let tint: Color
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                // 跟卡面同一个光向：上亮下暗。平涂的色块看着像色板，不像物件。
                .background {
                    LinearGradient(
                        colors: [tint.opacity(0.22), tint.opacity(0.10)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint.opacity(0.14), lineWidth: 0.5)
                }

            Text(title)
                .font(.cardTitle)
                .foregroundStyle(AppTheme.ink)

            Spacer(minLength: Space.sm)

            trailing
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    init(icon: String, title: String, tint: Color) {
        self.init(icon: icon, title: title, tint: tint) { EmptyView() }
    }
}

/// 把 `.pickerStyle(.menu)` 自带的左内边距抵掉，让它的值和同一张卡里
/// `TextField` 的值左对齐。
///
/// 校对页那张卡上，「商家」「日期」用 TextField，「付款人」「分类」用菜单 Picker，
/// 后者的值比前者多缩进一截，四行标签对齐、值却不对齐。
///
/// **刻意不换掉 Picker**：打磨记录里当时考虑的修法是改成自定义 `Menu` + 自绘标签，
/// 但那会动到付款人选择这个核心交互，而快照工具点不了菜单、验证不了行为。
/// 负边距纯粹是视觉偏移，一行代码、零交互改动、随时可撤。
struct MenuPickerAlignment: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.leading, -Space.md)
    }
}

// MARK: - 运动

/// 卡片入场：淡入 + 轻微上浮，按次序错开。
///
/// 静态截图里看不出来，但这是「活的产品」和「设计稿」的分界——
/// 一屏内容整块瞬间出现，读起来像一张贴图；错开几十毫秒依次落位，
/// 才有东西被摆上来的感觉。
///
/// 幅度刻意压得很小（12pt、0.35s）：这是**质感**不是特效，
/// 用户不该注意到它，只该觉得「这个 app 挺顺」。
struct CardEntrance: ViewModifier {
    let index: Int

    @State private var appeared = Self.skipsAnimation

    /// 快照工具跑的时候直接从终态开始。
    ///
    /// 否则 `ImageRenderer` 在动画还没跑完时就截图，渲出来是半透明的卡片——
    /// 那既毁了快照的可读性，也毁了我拿它做视觉验证的整条路子。
    /// 这是唯一一处为测试留的旁路，就地说明白。
    private static var skipsAnimation: Bool {
        ProcessInfo.processInfo.environment["UI_SNAPSHOT_OUT"] != nil
    }

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)
            .onAppear {
                guard !appeared else { return }
                withAnimation(.easeOut(duration: 0.35).delay(Double(index) * 0.05)) {
                    appeared = true
                }
            }
    }
}

extension View {
    /// 依次落位。`index` 决定错开多久。
    func cardEntrance(_ index: Int) -> some View {
        modifier(CardEntrance(index: index))
    }
}
