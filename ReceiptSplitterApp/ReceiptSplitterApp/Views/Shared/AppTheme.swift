import ReceiptSplitterCore
import SwiftUI
import UIKit

enum AppTheme {
    static let inkHex = "#171D43"
    static let mutedHex = "#475A80"
    static let quietHex = "#506184"
    static let backgroundHex = "#E9EFFA"
    static let surfaceHex = "#FFFFFF"
    static let surfaceTintHex = "#ECF3FF"
    static let lineHex = "#CFDAEF"
    static let lineSoftHex = "#DFE7F6"
    static let chipTintHex = "#E1EBFF"
    static let primaryHex = "#264FC2"
    static let negativeHex = "#AA2953"
    static let selfHex = "#006681"
    static let alexHex = "#3753A4"
    static let miaHex = "#A33776"
    static let benHex = "#6746A7"
    static let warmHex = "#8A3894"
    static let stoneHex = "#435D78"

    static let personColorPalette = [selfHex, alexHex, miaHex, benHex, warmHex, stoneHex]
    static let pantryPalette = [primaryHex, selfHex, miaHex, benHex, stoneHex, warmHex]

    // 只在显示时对照历史色号。改名或保存其他字段时仍保留账本里的原值。
    private static let previousColors = [
        "5B7F75": primaryHex, "4AC7A1": selfHex, "5C96B1": alexHex,
        "D88090": miaHex, "947D99": benHex, "D89161": warmHex, "8A9278": stoneHex
    ]

    static func displayHex(_ stored: String) -> String {
        guard stored.hasPrefix("#") else { return stored }
        return previousColors[stored.dropFirst().uppercased()] ?? stored
    }

    static func paletteColor(_ stored: String) -> Color {
        let light = displayHex(stored).uppercased()
        let night: String
        switch light {
        case primaryHex: return primary
        case negativeHex: return negative
        case selfHex: night = "#64DCF6"
        case alexHex: night = "#91B9FF"
        case miaHex: night = "#FF9FD1"
        case benHex: night = "#BEAEFF"
        case warmHex: night = "#EDA4FF"
        case stoneHex: night = "#ACCADF"
        default: return Color(hex: stored)
        }
        return Color(lightHex: light, darkHex: night)
    }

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
        return paletteColor(hex)
    }

    static let ink = Color(lightHex: inkHex, darkHex: "#F1F7FF")
    static let muted = Color(lightHex: mutedHex, darkHex: "#B0C2E0")
    static let quiet = Color(lightHex: quietHex, darkHex: "#A1B5DA")
    static let background = Color(lightHex: backgroundHex, darkHex: "#080F24")
    static let surface = Color(lightHex: surfaceHex, darkHex: "#17284B")
    static let surfaceTint = Color(lightHex: surfaceTintHex, darkHex: "#223960")
    static let line = Color(lightHex: lineHex, darkHex: "#33476C")
    static let lineSoft = Color(lightHex: lineSoftHex, darkHex: "#30456A")
    static let chipTint = Color(lightHex: chipTintHex, darkHex: "#243D69")
    static let lightSurface = Color(lightHex: "#F4F8FF", darkHex: "#101E3B")
    static let cardShadow = Color(hex: "#243F91").opacity(0.09)
    static let focusStart = Color(lightHex: "#D6F7FF", darkHex: "#95ECFF")
    static let focusEnd = Color(lightHex: "#A5DFFF", darkHex: "#71C7FF")
    static let focusInk = Color(hex: "#102E70")
    static let primary = Color(lightHex: primaryHex, darkHex: "#78DEFF")
    static let negative = Color(lightHex: negativeHex, darkHex: "#FFA6BF")
    static let onAccent = Color(lightHex: surfaceHex, darkHex: "#101A40")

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

    /// 小票印的是日历日，按 UTC 读年月日，再与使用者当地的今天比较。
    static func receiptDay(_ date: Date, now: Date = .now, local: Calendar = .current) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var civil = utc
        civil.timeZone = local.timeZone
        let today = utc.date(from: civil.dateComponents([.year, .month, .day], from: now)) ?? now
        return HistoryStep.day(date, now: today, calendar: utc, weekday: true)
    }

    // 消费日期按票面日读，流水发生时间按手机时区读。中文次序、数字及 24 小时制不随地区变。
    static func receiptDate(_ date: Date) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return fullDate(date, calendar: utc)
    }

    static func civilDay(_ date: Date) -> String {
        fullDate(date, calendar: .current)
    }

    private static func fullDate(_ date: Date, calendar: Calendar) -> String {
        let year = gregorian(calendar).component(.year, from: date)
        return "\(year)年" + monthDay(date, calendar: calendar)
    }

    static func monthDay(_ date: Date, calendar: Calendar = .current) -> String {
        let local = gregorian(calendar)
        return "\(local.component(.month, from: date))月\(local.component(.day, from: date))日"
    }

    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = gregorian(calendar).dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", locale: Locale(identifier: "en_US_POSIX"), parts.hour ?? 0, parts.minute ?? 0)
    }

    static func timestamp(_ date: Date, calendar: Calendar = .current) -> String {
        monthDay(date, calendar: calendar) + " " + clock(date, calendar: calendar)
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var local = Calendar(identifier: .gregorian)
        local.locale = calendar.locale
        local.timeZone = calendar.timeZone
        return local
    }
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

                    selection = value
                } label: {
                    Text(title(value))
                        .font(.fieldLabel)
                        .foregroundStyle(selection == value ? AppTheme.onAccent : AppTheme.muted)
                        // 兜底：标签再长也是把字缩小，而不是把控件顶出容器。
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: fills ? nil : fixedSegmentWidth)
                        .padding(.horizontal, fills ? 8 : (fixedSegmentWidth == nil ? flexibleHorizontalPadding : 0))
                        .frame(minWidth: 44, maxWidth: fills ? .infinity : nil,
                               minHeight: max(44, segmentHeight))
                        .background {
                            if selection == value {
                                Capsule()
                                    .fill(AppTheme.primary)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(value))
                .accessibilityValue(selection == value ? "已选择" : "")
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(3)
        .accessibilityElement(children: .contain)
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
        let base = AppTheme.paletteColor(colorHex)
        Text(String(name.prefix(1)).uppercased())
            .font(.system(size: size * 0.41, weight: .bold))
            .foregroundStyle(base)
            .frame(width: size, height: size)
            .background(base.opacity(0.11), in: Circle())
            .accessibilityHidden(true)
    }
}

/// 小号「添加」动作共用的图标与尺寸。调用处保留所在表面的配色和按钮行为；
/// 工具栏也可复用这个 label，由系统负责外观，不额外叠一层圆底。
/// 首屏 CircularIconButton 和英雄面板 HeroCircleButton 属于另一层级。
struct AddButtonLabel: View {
    private static let size: CGFloat = 44

    var body: some View {
        Image(systemName: "plus")
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(width: Self.size, height: Self.size)
    }
}

struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(configuration.isPressed ? AppTheme.surfaceTint : .clear)
    }
}

typealias RowButtonStyle = CardButtonStyle

/// 按开关决定要不要套卡片外壳。
struct OptionalCard: ViewModifier {
    let enabled: Bool
    var cornerRadius: CGFloat = Radius.card

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.moduleCard(light: cornerRadius == Radius.compact)
        } else {
            content
        }
    }
}

enum FishPose: String {
    case peek, sleep, count, box, rewind, done, search, call
}

struct FishFigure: View {
    let pose: FishPose
    let width: CGFloat

    var body: some View {
        Image(decorative: "Fish-" + pose.rawValue)
            .resizable()
            .scaledToFit()
            .frame(width: width)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String? = nil
    var tint: Color = AppTheme.primary
    var pose: FishPose? = nil

    var body: some View {
        VStack(spacing: Space.md) {
            if let pose {
                FishFigure(pose: pose, width: 108)
            } else {
                Image(systemName: icon)
                    .font(.largeTitle)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.rowTitle)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.supporting)
                    .foregroundStyle(AppTheme.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}

/// 阴影只画在模块底板，行和图标保持平面。
private struct ModuleCard: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let light: Bool
    let vertical: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.module, style: .continuous)
        content
            .padding(.horizontal, Space.lg)
            .padding(.vertical, vertical)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(light ? AppTheme.lightSurface : AppTheme.surface)
                    .overlay {
                        if scheme == .dark { shape.strokeBorder(AppTheme.line.opacity(0.55), lineWidth: 1) }
                    }
                    .shadow(color: light || scheme == .dark ? .clear : AppTheme.cardShadow, radius: 10, y: 4)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func moduleCard(light: Bool = false, vertical: CGFloat = Space.lg) -> some View {
        modifier(ModuleCard(light: light, vertical: vertical))
    }

    func moduleTile() -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
        return frame(maxWidth: .infinity)
            .padding(Space.md)
            .background(AppTheme.surfaceTint, in: shape)
            .contentShape(shape)
    }
}

struct ModuleIcon: View {
    let symbol: String
    var tint = AppTheme.primary
    var size = Space.xxl

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.51, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(AppTheme.surfaceTint, in: RoundedRectangle(cornerRadius: Radius.small))
            .accessibilityHidden(true)
    }
}

struct RowRule: View {
    var iconSize = Space.rowIcon
    var body: some View {
        AppTheme.lineSoft.frame(height: 0.75)
            .padding(.leading, iconSize == 0 ? 0 : iconSize + Space.md)
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// 两块入口按较宽的一块等分。账单行先量金额，余下空间留给会换行的店名。
/// 只要横排放不下就换轴，避免小字或长金额把另一列挤出屏幕。
struct AdaptivePair: Layout {
    enum Style { case tiles, amount }
    var style: Style = .tiles
    var stacked = false

    static func amountFrame(width: CGFloat, amount: CGSize, y: CGFloat) -> CGRect {
        CGRect(x: width - amount.width, y: y, width: amount.width, height: amount.height)
    }

    private func frames(width: CGFloat?, views: Subviews) -> [CGRect] {
        guard views.count == 2 else { return [] }
        let left = views[0].sizeThatFits(.unspecified)
        let right = views[1].sizeThatFits(.unspecified)
        let widest = max(left.width, right.width)
        let natural = style == .tiles ? 2 * widest : left.width + right.width
        let available = width ?? natural + Space.md
        let minimum = style == .tiles ? 2 * widest : Space.minimumRowLabel + right.width
        if !stacked && minimum + Space.md <= available {
            let second = style == .tiles ? (available - Space.md) / 2 : right.width
            let first = available - Space.md - second
            let height = max(views[0].sizeThatFits(.init(width: first, height: nil)).height,
                             views[1].sizeThatFits(.init(width: second, height: nil)).height)
            // A long merchant can take twice as many lines beside a large amount.
            if style == .tiles || height <= left.height + Space.sm + right.height ||
                height <= views[0].sizeThatFits(.init(width: available, height: nil)).height + Space.sm + right.height {
                return [CGRect(x: 0, y: 0, width: first, height: height),
                        Self.amountFrame(width: available, amount: CGSize(width: second, height: height), y: 0)]
            }
        }
        let top = views[0].sizeThatFits(.init(width: available, height: nil))
        let bottom = views[1].sizeThatFits(.init(width: available, height: nil))
        return [CGRect(x: 0, y: 0, width: available, height: top.height),
                Self.amountFrame(width: available, amount: bottom, y: top.height + Space.sm)]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(width: proposal.width, views: subviews).reduce(CGRect.zero) { $0.union($1) }.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, views: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.midX, y: bounds.minY + frame.midY),
                       anchor: .center, proposal: .init(frame.size))
        }
    }
}

struct RowAmount: View {
    let value: String
    var body: some View {
        Text(value).font(.rowAmount).lineLimit(1).minimumScaleFactor(0.2)
    }
}

/// 固定操作栏由 safeAreaInset 预留实际高度，键盘和大字号也不会盖住末行。
extension View {
    func actionBar<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Space.sm, content: actions).actionSurface()
        }
    }

    func actionSurface() -> some View {
        self.dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .background(AppTheme.surface, ignoresSafeAreaEdges: .bottom)
            .overlay(alignment: .top) { RowRule(iconSize: 0) }
    }

    func moduleForm() -> some View {
        scrollContentBackground(.hidden)
            .background(AppTheme.background.ignoresSafeArea())
            .listSectionSpacing(Space.lg)
            .foregroundStyle(AppTheme.ink)
            .tint(AppTheme.primary)
    }
}

// 搬家视图内嵌在导入流程里。仅对它的滚动内容加整组底板，保留原来的选择和提交逻辑。
private struct MigrationKey: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    var migrationPage: Bool {
        get { self[MigrationKey.self] }
        set { self[MigrationKey.self] = newValue }
    }
}

extension View {
    func migrationPage() -> some View { environment(\.migrationPage, true) }
}

private struct ScrollSurface<Content: View>: View {
    @Environment(\.migrationPage) private var migration
    let scroll: ScrollView<Content>
    var body: some View {
        if migration {
            ScrollView {
                scroll.content
                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: Radius.module))
                    .padding(Space.lg)
            }.modifier(AppScreenBackground())
        } else {
            scroll.modifier(AppScreenBackground())
        }
    }
}

@MainActor extension ScrollView {
    func appScreenBackground() -> some View { ScrollSurface(scroll: self) }
}

struct AppScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(AppBackground())
            .foregroundStyle(AppTheme.ink)
    }
}

struct AppBackground: View {
    var body: some View {
        AppTheme.background
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

extension View {
    /// 搬家指引、待录入小票都已经在整组底板里，只在内容间留空。
    func appCard(padding: CGFloat) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, padding / 2)
    }

    func appScreenBackground() -> some View {
        modifier(AppScreenBackground())
    }

    /// Reserves space above the floating glass tab bar on pushed screens.
    /// The TabView's `safeAreaInset` only reaches the four tab roots — SwiftUI
    /// drops the extra safe area inside navigation destinations — so every
    /// pushed scroll screen needs to claim the clearance itself.
    func glassTabBarClearance(_ needed: Bool = true) -> some View {
        safeAreaPadding(.bottom, needed ? 84 : 0)
    }

    /// RootTabView 给整棵子树的环境，只含环境不含布局。
    /// 快照必须套同一套：裸 NavigationStack 会落到系统蓝，既报假阳性，也看不见真的 tint 回归。
    func appRootEnvironment() -> some View {
        tint(AppTheme.primary)
    }

    /// 内容在安全区内滚动，顶部的实色衬底与水面第一行相连。
    func oceanScreen() -> some View {
        clipped()
            .foregroundStyle(AppTheme.ink)
            .background {
                AppTheme.background.ignoresSafeArea()
                    .overlay {
                        GeometryReader { proxy in
                            let top = proxy.safeAreaInsets.top
                            AppTheme.heroTop.frame(height: top)
                                .offset(y: -top)
                        }
                        .allowsHitTesting(false)
                    }
            }
            // 透明背景保留水面。导航栏背景可见时栏内配色才生效，避免覆盖整个窗口的外观。
            .toolbarBackground(Color.clear, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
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
    static let heroTop = Color(lightHex: "#264FAE", darkHex: "#101D42")
    static let heroBottom = Color(lightHex: "#253B91", darkHex: "#132B59")
    static let glow = Color(lightHex: "#64C4FF", darkHex: "#3686DE")
    static let onHero = Color.white
    static let onHeroMuted = Color(lightHex: "#E1ECFF", darkHex: "#CDDEFA")
    static let onHeroDebt = Color(lightHex: "#FFD8E7", darkHex: "#FFA6BF")
}

private struct Waterline: Shape {
    let offset: CGFloat
    var depth: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: rect.midY))
        p.addCurve(to: CGPoint(x: rect.width, y: rect.midY),
                   control1: CGPoint(x: rect.width * 0.36, y: offset),
                   control2: CGPoint(x: rect.width * 0.65, y: rect.height - offset))
        p.addLine(to: CGPoint(x: rect.width, y: rect.maxY + depth))
        p.addLine(to: CGPoint(x: 0, y: rect.maxY + depth))
        p.closeSubpath()
        return p
    }
}

private struct OceanEdge: View {
    var floatingCard = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: reduceMotion)) { context in
            let drift = reduceMotion ? 0 : 10 * sin(context.date.timeIntervalSinceReferenceDate * 0.6)
            ZStack {
                if floatingCard {
                    Waterline(offset: 98 - drift, depth: Space.waterOverlap - Space.sm).fill(AppTheme.glow.opacity(0.26))
                        .offset(y: -Space.waterOverlap + Space.sm)
                    Waterline(offset: -70 + drift, depth: Space.waterOverlap - Space.md).fill(AppTheme.glow.opacity(0.16))
                        .offset(y: -Space.waterOverlap + Space.md)
                }
                Waterline(offset: 49 - drift).fill(AppTheme.glow.opacity(0.36))
                Waterline(offset: drift - 12).fill(AppTheme.background)
            }
        }
        .frame(height: Space.waterOverlap)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct HeroPanel<Content: View>: View {
    var spacing: CGFloat = Space.md
    var pose: FishPose? = nil
    var hidesFigure = false
    var floatingCard = false
    @ViewBuilder var content: Content

    private var bottomInset: CGFloat {
        if floatingCard { return Space.waterOverlap }
        guard let pose else { return Space.xxl }
        return pose == .peek ? 64 : 90
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(.horizontal, floatingCard ? Space.lg : Space.xl)
        .padding(.top, Space.lg)
        .padding(.bottom, bottomInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(colors: [AppTheme.heroTop, AppTheme.heroBottom],
                           startPoint: .top, endPoint: .bottom)
                .overlay {
                    RadialGradient(colors: [AppTheme.glow.opacity(0.28), .clear],
                                   center: .bottomTrailing, startRadius: 0, endRadius: 160)
                        .mask(LinearGradient(colors: [.clear, AppTheme.onHero], startPoint: .top, endPoint: .center))
                }
                .overlay(alignment: .bottomTrailing) {
                    ZStack {
                        Circle().stroke(AppTheme.onHero.opacity(0.23)).frame(width: 25, height: 25)
                        Circle().fill(AppTheme.onHero.opacity(0.2)).frame(width: 7, height: 7)
                            .offset(x: -21, y: -17)
                    }
                    .padding(.trailing, Space.xl)
                    .padding(.bottom, floatingCard ? Space.waterOverlap + Space.lg : Space.xxl)
                    .accessibilityHidden(true)
                }
                .overlay(alignment: .bottom) { OceanEdge(floatingCard: floatingCard).offset(y: Space.lg) }
        }
        .overlay(alignment: .bottomTrailing) {
            if let pose, !hidesFigure {
                FishFigure(pose: pose, width: 84)
                    .padding(.trailing, Space.xl)
                    .offset(y: pose == .peek ? -Space.xs : -Space.sm)
            }
        }
        // 把实际布局终点放在卡片上沿，水面继续绘制到卡后。
        .padding(.bottom, floatingCard ? -Space.waterOverlap : Space.lg)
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
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 48, height: 48)
                .background(filled ? AnyShapeStyle(AppTheme.onHero.opacity(0.92)) : AnyShapeStyle(AppTheme.onHero.opacity(0.13)))
                .foregroundStyle(filled ? AppTheme.heroTop : AppTheme.onHero.opacity(0.92))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct DarkSegmentedControl<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(values, id: \.self) { value in
                segment(for: value)
            }
        }
        .padding(3)
        .background(Capsule().fill(AppTheme.onHero.opacity(0.12)))
        .accessibilityElement(children: .contain)
    }

    // 拆成独立方法：整段写在 body 里编译器类型检查会超时。
    private func segment(for value: Value) -> some View {
        let isSelected = selection == value
        let textColor: Color = isSelected ? AppTheme.heroTop : AppTheme.onHero

        return Button {
            selection = value
        } label: {
            Text(title(value))
                .font(.fieldLabel)
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, Space.md)
                .frame(minWidth: 44, minHeight: 44)
                .background { pill(isSelected: isSelected) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title(value))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder
    private func pill(isSelected: Bool) -> some View {
        if isSelected {
            Capsule()
                .fill(AppTheme.onHero)
        }
    }
}

struct DarkCurrencyPicker: View {
    @Binding var selection: Currency

    var body: some View {
        Menu {
            Picker("货币", selection: $selection) {
                ForEach(Currency.allCases, id: \.self) { currency in
                    Text(currency.rawValue).tag(currency)
                }
            }
        } label: {
            HStack(spacing: Space.xs) {
                Text(selection.rawValue).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption.bold())
                    .accessibilityHidden(true)
            }
            .foregroundStyle(AppTheme.onHero)
            .fixedSize()
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("货币")
            .accessibilityValue(selection.rawValue)
        }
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
        case .dining: paletteColor(warmHex)
        case .groceries: paletteColor(selfHex)
        case .transport: paletteColor(alexHex)
        case .entertainment: paletteColor(benHex)
        case .home: paletteColor(primaryHex)
        case .health: paletteColor(miaHex)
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
    static let metricSmall = Font.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit()
    /// 卡片标题。
    static let cardTitle = Font.body.weight(.semibold)
    /// 行标题。
    static let rowTitle = Font.callout.weight(.semibold)
    /// 数字上方那种小标签，带字距。
    static let fieldLabel = Font.system(.caption).weight(.semibold)
    /// 说明文字。
    static let supporting = Font.footnote
    static let rowAmount = Font.system(.body, design: .rounded).weight(.semibold).monospacedDigit()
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
    static let waterOverlap: CGFloat = 38
    static let rowIcon: CGFloat = 42
    static let minimumRowLabel: CGFloat = 140
    static let peekWidth: CGFloat = 96
    static let peekMinimum: CGFloat = 60
    static let xs: CGFloat = 4
    static let iconLabel: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 28
}

/// 圆角按容器层级取值；胶囊和圆形继续用 Capsule / Circle，不靠大数模拟。
/// 保留主力 18 / 24 和四个首页共用的 32；小控件的 10 / 12 / 14 收到 12。
enum Radius {
    static let module: CGFloat = 20
    static let chart: CGFloat = 4       // 图表扇区、柱端，不能套卡片圆角
    static let small: CGFloat = 12      // 图标色块、短条、卡内按钮和输入框
    static let compact: CGFloat = 18    // 紧凑卡片、列表行、分账网格与提示条
    static let card: CGFloat = 24       // 标准分节卡、整组列表和浮动面板
    static let hero: CGFloat = 32       // 四个首页共用的深色英雄面板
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AdaptiveHStack(spacing: 0, alignment: .center) {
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
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                if index < items.count - 1 {
                    if typeSize.isAccessibilitySize {
                        RowRule(iconSize: 0).padding(.vertical, Space.sm)
                    } else {
                        Rectangle().fill(AppTheme.line).frame(width: 1, height: 26)
                            .padding(.trailing, Space.md)
                    }
                }
            }
        }
    }
}

/// 分节标题和附注。
struct CardHeader<Trailing: View>: View {
    let icon: String
    let title: String
    let tint: Color
    @ViewBuilder var trailing: Trailing

    var body: some View {
        AdaptiveHStack(spacing: Space.sm, alignment: .center) {
            HStack(spacing: Space.sm) {
                ModuleIcon(symbol: icon, tint: tint)
                Text(title).font(.cardTitle).foregroundStyle(AppTheme.ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
/// 保留原生付款人 Picker，抵消菜单按钮的内缩，让选中值与其他输入项左对齐。
struct MenuPickerAlignment: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.leading, -Space.md)
    }
}
