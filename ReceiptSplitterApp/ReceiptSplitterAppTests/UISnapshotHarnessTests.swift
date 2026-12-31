import XCTest
import SwiftUI
@testable import ReceiptSplitterApp
import ReceiptSplitterCore

/// Dev-only 视觉快照工具：用 `ImageRenderer` 把各界面渲染成 PNG，供 UI 打磨时
/// 做前后对比。比驱动模拟器点按更确定，还能覆盖手点不到的状态——空态、超长
/// 文本、Dynamic Type 放大、SE 窄屏。
///
/// 默认跳过（未设 `UI_SNAPSHOT_OUT` 时直接 return），不拖慢日常测试。
///
/// 跑法——`TEST_RUNNER_` 前缀在这套工程里不生效（xcodebuild 把它当成构建设置，
/// 进程里读不到，测试会一声不响地 skip 掉），要用 simctl 往模拟器里塞环境变量：
///   xcrun simctl spawn <UDID> launchctl setenv UI_SNAPSHOT_OUT /path/dir
///   xcrun simctl spawn <UDID> launchctl setenv UI_SNAPSHOT_CASES light   # 可选
///   xcrun simctl spawn <UDID> launchctl setenv UI_SNAPSHOT_SCREENS settings  # 可选
///   xcodebuild test -workspace ... -destination 'id=<UDID>' \
///     -only-testing:ReceiptSplitterAppTests/UISnapshotHarnessTests
/// 截完记得 `launchctl unsetenv` 收拾干净，否则以后每次跑测试都会顺手写一遍图。
///
/// 已知不稳：材质模糊（`.ultraThinMaterial` 那类）每次截出来深浅略有出入——同一份
/// 代码连跑两遍，统计页空态那个圆的像素就对不上（单通道能差 140+）。做前后对比时
/// 这类圆形色块的差异不算回归，看几何位置有没有动就行。
@MainActor
final class UISnapshotHarnessTests: XCTestCase {
    private var outputDirectory: URL?

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["UI_SNAPSHOT_OUT"] else { return }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        outputDirectory = url
    }

    func testAddButtonIsAtLeast44Points() {
        let label = UIHostingController(rootView: AddButtonLabel())
        let size = label.sizeThatFits(in: CGSize(width: 100, height: 100))
        XCTAssertGreaterThanOrEqual(min(size.width, size.height), 44)
    }

    func testLongMerchantDoesNotTakeMoreSpaceThanStacking() {
        func height<V: View>(_ view: V, width: CGFloat) -> CGFloat {
            UIHostingController(rootView: view.environment(\.dynamicTypeSize, .large))
                .sizeThatFits(in: CGSize(width: width, height: 1000)).height
        }
        let name = "NORTH PACIFIC INTERNATIONAL WHOLESALE MARKET AND GARDEN CENTER"
        let title = HStack(spacing: Space.md) {
            Color.clear.frame(width: Space.rowIcon, height: Space.rowIcon)
            Text(name).font(.rowTitle).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        let amount = HStack(spacing: Space.sm) {
            RowAmount(value: "$1234567.89")
            Image(systemName: "chevron.right").font(.caption.bold())
        }
        for width: CGFloat in [296, 318, 337] {
            let actual = height(AdaptivePair(style: .amount) {
                title
                amount
            }, width: width)
            let stacked = height(AdaptivePair(style: .amount, stacked: true) {
                title
                amount
            }, width: width)
            XCTAssertLessThanOrEqual(actual, stacked + 1, "Wasted height at width \(width)")
        }
    }

    func testNetLeavesSpaceForFish() {
        for width: CGFloat in [320, 393] {
            let available = width - 2 * Space.lg
            for value in ["+$58.77", "+$1,258.77", "-$12,480.50"] {
                let host = UIHostingController(rootView: Text(value).displayNumber(size: 46).fixedSize())
                let text = host.sizeThatFits(in: CGSize(width: 800, height: 100)).width
                let figure = NetLayout.figureWidth(available: available, text: text)
                if value == "+$58.77" { XCTAssertGreaterThan(figure, 0) }
                if figure > 0 {
                    XCTAssertGreaterThanOrEqual(available - Space.md - figure - text, Space.lg - 0.01, "\(width) \(value)")
                }
            }
        }
    }

    func testMoneyColumnStaysTrailing() {
        for width: CGFloat in [256, 329] {
            for value in ["$48.54", "$1,258.77", "-$12,480.50"] {
                let host = UIHostingController(rootView: RowAmount(value: value).fixedSize())
                let size = host.sizeThatFits(in: CGSize(width: 800, height: 100))
                let frame = AdaptivePair.amountFrame(width: width, amount: size, y: 0)
                XCTAssertEqual(frame.maxX, width, accuracy: 0.01)
                XCTAssertEqual(frame.width, size.width, accuracy: 0.01)
            }
        }
    }

    func testPrintedDayUsesLocalTodayWithoutShiftingPrintedDate() {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(secondsFromGMT: -7 * 3600)!
        var utc = local
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = utc.date(from: DateComponents(year: 2026, month: 9, day: 2))!
        XCTAssertEqual(AppDateFormat.receiptDay(date, now: date.addingTimeInterval(86400), local: local), "今天")
        XCTAssertEqual(AppDateFormat.receiptDay(date, now: date.addingTimeInterval(172800), local: local), "昨天")
        XCTAssertEqual(AppDateFormat.receiptDay(date, now: date.addingTimeInterval(259200), local: local), "9月2日 周三")
        XCTAssertEqual(AppDateFormat.receiptDay(date, now: date.addingTimeInterval(365 * 86400), local: local), "2026年9月2日 周三")
    }

    func testChineseTimestampIsIndependentOfRegion() throws {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: -7 * 3600))
        let noon = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 9, day: 2, hour: 12)))
        let morning = try XCTUnwrap(local.date(from: DateComponents(year: 2026, month: 9, day: 2, hour: 3, minute: 5)))
        for region in ["en_US", "zh_CN"] {
            local.locale = Locale(identifier: region)
            XCTAssertEqual(AppDateFormat.timestamp(noon, calendar: local), "9月2日 12:00")
            XCTAssertEqual(AppDateFormat.timestamp(morning, calendar: local), "9月2日 03:05")
        }
    }

    /// 卡片要从页面底色里浮出来，轻卡介于两者之间。以前这几种颜色几乎一样，整页看着是平的一片。
    func testCardsStandOutFromPage() {
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            func contrast(_ first: Color, _ second: Color) -> Float {
                let levels = [first, second].map { color in
                    let rgb = color.resolve(in: environment)
                    return 0.2126 * rgb.linearRed + 0.7152 * rgb.linearGreen + 0.0722 * rgb.linearBlue + 0.05
                }
                return max(levels[0], levels[1]) / min(levels[0], levels[1])
            }
            XCTAssertGreaterThanOrEqual(contrast(AppTheme.surface, AppTheme.background), 1.12, "\(scheme) 主卡")
            XCTAssertGreaterThanOrEqual(contrast(AppTheme.lightSurface, AppTheme.background), 1.05, "\(scheme) 轻卡")
            XCTAssertGreaterThanOrEqual(contrast(AppTheme.surfaceTint, AppTheme.surface), 1.08, "\(scheme) 卡里的小块")
        }
    }

    func testModuleTextContrast() {
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            func luminance(_ color: Color) -> Float {
                let rgb = color.resolve(in: environment)
                return 0.2126 * rgb.linearRed + 0.7152 * rgb.linearGreen + 0.0722 * rgb.linearBlue
            }
            func check(_ text: Color, on surface: Color) {
                let a = luminance(text)
                let b = luminance(surface)
                let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(scheme) \(text) / \(surface)")
            }
            for surface in [AppTheme.background, AppTheme.lightSurface, AppTheme.surface, AppTheme.surfaceTint, AppTheme.chipTint] {
                for text in [AppTheme.ink, AppTheme.muted, AppTheme.quiet, AppTheme.primary, AppTheme.negative] {
                    check(text, on: surface)
                }
            }
            for surface in [AppTheme.heroTop, AppTheme.heroBottom] {
                for text in [AppTheme.onHero, AppTheme.onHeroMuted, AppTheme.onHeroDebt] {
                    check(text, on: surface)
                }
            }
            for hex in AppTheme.personColorPalette {
                let accent = AppTheme.paletteColor(hex)
                check(AppTheme.onAccent, on: accent)
                for surface in [AppTheme.surface, AppTheme.lightSurface, AppTheme.surfaceTint] {
                    check(accent, on: surface)
                }
            }
            check(AppTheme.focusInk, on: AppTheme.onHero)
            check(AppTheme.focusInk, on: AppTheme.focusStart)
            check(AppTheme.focusInk, on: AppTheme.focusEnd)
            check(AppTheme.onAccent, on: AppTheme.primary)
        }
    }

    func testRenderAllScreens() throws {
        guard let outputDirectory else { throw XCTSkip("未设 UI_SNAPSHOT_OUT") }

        // 只渲染环境变量点名的用例，省时间；不指定就全渲。
        let requested = ProcessInfo.processInfo.environment["UI_SNAPSHOT_CASES"]?
            .split(separator: ",").map(String.init)
        // 同理再按界面名筛一道：盯着一个界面来回改的时候，全渲一轮九个界面要一分半，
        // 单渲一个十几秒。名字对应 `screens()` 里的 `Screen.name`。
        let requestedScreens = ProcessInfo.processInfo.environment["UI_SNAPSHOT_SCREENS"]?
            .split(separator: ",").map(String.init)
        let cases: [(name: String, size: CGSize, style: UIUserInterfaceStyle, type: UIContentSizeCategory)] = [
            ("light", Self.iPhone15, .light, .large),
            ("dark", Self.iPhone15, .dark, .large),
            ("se", Self.iPhoneSE, .dark, .large),
            ("xxl", Self.iPhone15, .dark, .accessibilityExtraLarge),
            // 系统能调到的最大字号。固定宽度的输入框在这一档才会撑破卡片，
            // 被圆角裁掉的恰好是右对齐的金额本身。
            ("ax5", Self.iPhone15, .light, .accessibilityExtraExtraExtraLarge),
        ].filter { requested?.contains($0.name) ?? true }

        for testCase in cases {
            // 每个用例重新建一遍界面：`screens()` 里的 view model 是可变的，跨用例
            // 复用同一批实例会把上一张图留下的状态带进下一张。
            let screens = Self.screens().filter { requestedScreens?.contains($0.name) ?? true }
            for screen in screens {
                // 每张单独一个 autorelease pool：高画布那几页一张位图就是
                // 1179×10200×4 ≈ 48MB，攒到测试方法结束才释放会被模拟器
                // 直接 jetsam 掉（报"Test crashed with signal kill"）。
                autoreleasepool {
                    let size = CGSize(width: testCase.size.width, height: screen.height ?? testCase.size.height)
                    guard let image = Self.snapshot(
                        screen.content,
                        size: size,
                        style: testCase.style,
                        contentSize: testCase.type
                    ).image else {
                        print("⚠️ 渲染失败：\(screen.name)-\(testCase.name)")
                        return
                    }
                    let url = outputDirectory.appendingPathComponent("\(screen.name)-\(testCase.name).png")
                    try? image.pngData()?.write(to: url)
                }
            }
        }
        print("UI snapshots written to \(outputDirectory.path)")
    }

    /// 快照默认 skip。上一轮把 `fridge` 画布加到 2800pt，@3x 变成 8400px，
    /// 超过 Metal 常见 8192 纹理边，`drawHierarchy` 报 Render server error，
    /// 真渲快照会崩；日常测试抓不到。这里不写文件，只渲 light，并禁止走 fallback。
    func testFridgeSnapshotScreensRenderWithoutCrashing() throws {
        let screens = Self.screens().filter {
            $0.name == "fridge" || $0.name == "fridge-urgency" || $0.name == "fridge-urgency-weeks"
        }
        XCTAssertEqual(
            screens.map(\.name).sorted(),
            ["fridge", "fridge-urgency", "fridge-urgency-weeks"]
        )
        for screen in screens {
            let height = screen.height ?? Self.iPhone15.height
            XCTAssertLessThanOrEqual(
                height * 3, 8192,
                "\(screen.name) 高 \(Int(height))pt @3x 会超过渲染纹理上限，drawHierarchy 必失败"
            )
            autoreleasepool {
                let size = CGSize(width: Self.iPhone15.width, height: height)
                let capture = Self.snapshot(
                    screen.content,
                    size: size,
                    style: .light,
                    contentSize: .large
                )
                XCTAssertNotNil(capture.image, "\(screen.name)-light 渲染失败")
                XCTAssertFalse(
                    capture.usedFallback,
                    "\(screen.name) 只能靠 layer.render 兜底——画布太高或层树太重，真快照会崩"
                )
            }
        }
    }

    /// 上一轮「全绿但卡片空白」：数据层有行，整张 `List` 理想高度是 0，行没画出来。
    /// 只渲 `FridgeUrgencyList`（没有蛋白质卡垫场），空白图会整张同色，`isBlank` 为真。
    func testFridgeUrgencyListRendersRowsNotJustAHeader() throws {
        let now = Self.snapshotNow
        let ledger = Self.demoUrgencyLedgerViewModel()
        let listing = FridgeUrgency.listing(
            from: ledger.pantryStockBatches(includeNonPerishable: true, asOf: now),
            now: now,
            calendar: Self.pacificCalendar,
            lastGroceryReceiptAt: ledger.receipts
                .filter { $0.category != .dining }
                .map(\.date)
                .max(),
            profiles: ledger.pantryProfiles
        )
        let sections = FridgeUrgency.sections(from: listing.rows)
        XCTAssertEqual(
            Set(sections.map(\.group)),
            [.perishable, .stable, .done],
            "demo 必须三段都有行，否则这测试又会变成空测"
        )
        XCTAssertGreaterThanOrEqual(sections.first { $0.group == .perishable }?.rows.count ?? 0, 1)
        XCTAssertGreaterThanOrEqual(sections.first { $0.group == .stable }?.rows.count ?? 0, 1)
        XCTAssertGreaterThanOrEqual(sections.first { $0.group == .done }?.rows.count ?? 0, 1)

        let list = FridgeUrgencyList(
            sections: sections,
            olderOverdueCount: listing.olderOverdueCount,
            olderCompletedCount: listing.olderCompletedCount,
            onMarkFinished: { _ in },
            onMarkWasted: { _ in },
            onSetPerishable: { _, _ in },
            onClear: { _ in }
        )
        .padding(22)
        .frame(width: 345, height: 640, alignment: .top)

        let capture = Self.snapshot(
            AnyView(list),
            size: CGSize(width: 393, height: 700),
            style: .light,
            contentSize: .large
        )
        guard let image = capture.image else {
            XCTFail("FridgeUrgencyList 渲染失败")
            return
        }
        XCTAssertFalse(capture.usedFallback, "列表自己都不该走到 layer.render 兜底")
        XCTAssertFalse(
            Self.isBlank(image),
            "FridgeUrgencyList 渲出来是空的——行没拿到高度，卡片会只剩标题"
        )
        let ink = Self.contrastingSampleCount(image)
        let headerOnly = FridgeUrgencyList(
            sections: sections.map { ($0.group, []) },
            olderOverdueCount: 0,
            olderCompletedCount: 0,
            onMarkFinished: { _ in },
            onMarkWasted: { _ in },
            onSetPerishable: { _, _ in },
            onClear: { _ in }
        )
        .padding(22)
        .frame(width: 345, height: 640, alignment: .top)
        let headerCapture = Self.snapshot(
            AnyView(headerOnly),
            size: CGSize(width: 393, height: 700),
            style: .light,
            contentSize: .large
        )
        let headerInk = headerCapture.image.map(Self.contrastingSampleCount) ?? 0
        XCTAssertGreaterThan(
            ink,
            headerInk + 8,
            "行没画出来：有行的图对比点 \(ink)，只有分段标题是 \(headerInk)。整张 List 塌缩时就是这种差。"
        )
        XCTAssertGreaterThan(ink, 20, "对比点太少，列表几乎是空的（\(ink)）")
    }

    /// 用真实 `UIWindow` 承载再截图：`ImageRenderer` 遇到 `NavigationStack` 会
    /// 直接崩（"No interface idiom was found"），而且拿不到真实安全区。
    private static func snapshot(
        _ view: AnyView,
        size: CGSize,
        style: UIUserInterfaceStyle,
        contentSize: UIContentSizeCategory,
        settleTime: TimeInterval = 0.4
    ) -> (image: UIImage?, usedFallback: Bool) {
        // Two objects that RootTabView hands down. Nothing is paired and no request leaves the harness.
        let unpaired = FishWeChatPairing.State(current: { nil }, save: { _ in }, loadPending: { nil }, savePending: { _ in }, now: { 0 })
        let root = view
            // Match the scene's explicit content scheme, independent of the status bar.
            .environment(\.colorScheme, style == .dark ? .dark : .light)
            .appRootEnvironment()
            .environmentObject(FishManualSession(
                directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), configured: { nil }))
            .environmentObject(FishWeChatPairing(state: unpaired, send: { _ in throw URLError(.notConnectedToInternet) }))
        let host = UIHostingController(rootView: root)
        // 必须挂到宿主 App 真实的 UIWindowScene 上：脱离 scene 的窗口
        // `drawHierarchy` 只会画出一片空白。
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: .zero)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.traitOverrides.preferredContentSizeCategory = contentSize
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        // 让 onAppear / 异步布局落定，否则会截到半成品。
        if settleTime > 0 { RunLoop.main.run(until: Date().addingTimeInterval(settleTime)) }

        let renderer = UIGraphicsImageRenderer(size: size)
        let drawn = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        // drawHierarchy 在某些环境下仍会给空白图；退回图层渲染（少了材质模糊，
        // 但布局是准的）。
        if isBlank(drawn) {
            return (
                renderer.image { context in
                    window.layer.render(in: context.cgContext)
                },
                true
            )
        }
        return (drawn, false)
    }

    /// 采样几个点判断是不是整张同色（即渲染失败）。
    private static func isBlank(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return true }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let first = Array(pixels[0..<4])
        for y in stride(from: 0, to: height, by: max(1, height / 40)) {
            for x in stride(from: 0, to: width, by: max(1, width / 20)) {
                let offset = (y * width + x) * 4
                if Array(pixels[offset..<(offset + 4)]) != first { return false }
            }
        }
        return true
    }

    /// 跟背景差得开的采样点个数。空卡几乎是 0，三段有行会高一个数量级。
    private static func contrastingSampleCount(_ image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let stepY = max(1, height / 40)
        let stepX = max(1, width / 20)
        let background = Array(pixels[0..<4])
        var count = 0
        for y in stride(from: 0, to: height, by: stepY) {
            for x in stride(from: 0, to: width, by: stepX) {
                let offset = (y * width + x) * 4
                let pixel = Array(pixels[offset..<(offset + 4)])
                let delta = zip(pixel, background).map { abs(Int($0) - Int($1)) }.max() ?? 0
                if delta > 18 { count += 1 }
            }
        }
        return count
    }

    // MARK: - 尺寸

    private static let iPhone15 = CGSize(width: 393, height: 852)
    private static let iPhoneSE = CGSize(width: 320, height: 568)

    // MARK: - 各界面

    private struct Screen {
        let name: String
        let content: AnyView
        /// 覆盖画布高度：长滚动页只截首屏看不到下半截，给个高画布一次拍全。
        var height: CGFloat?

        init(name: String, content: AnyView, height: CGFloat? = nil) {
            self.name = name
            self.content = content
            self.height = height
        }
    }

    static func fastestTimeline(_ measure: () -> TimeInterval) -> TimeInterval {
        (0..<3).map { _ in measure() }.min() ?? .infinity
    }

    static func timeHistory(_ ledger: LedgerViewModel, step: HistoryStep) {
        let fastest = fastestTimeline {
            let start = Date()
            let timeline = snapshot(AnyView(NavigationStack { LedgerHistoryView(ledger: ledger) }),
                                    size: iPhone15, style: .light, contentSize: .large, settleTime: 0)
            let elapsed = Date().timeIntervalSince(start)
            XCTAssertNotNil(timeline.image)
            return elapsed
        }
        let first = Date()
        let detail = snapshot(AnyView(NavigationStack { HistoryDetailView(ledger: ledger, step: step) }),
                              size: iPhone15, style: .light, contentSize: .large, settleTime: 0)
        let end = Date()
        XCTAssertNotNil(detail.image)
        print("HISTORY_RENDER timeline=\(fastest) detail=\(end.timeIntervalSince(first))")
        XCTAssertLessThan(fastest, 0.5)
    }

    func testHistoryScreensInLightAndDark() {
        let pages = Self.screens().filter { $0.name.hasPrefix("history") }
        XCTAssertEqual(pages.map(\.name), ["history", "history-amount", "history-split", "history-migration",
                                          "history-confirm", "history-empty"])
        for page in pages {
            for style in [UIUserInterfaceStyle.light, .dark] {
                autoreleasepool {
                    let size = CGSize(width: Self.iPhone15.width, height: page.height ?? Self.iPhone15.height)
                    let shot = Self.snapshot(page.content, size: size, style: style, contentSize: .large)
                    XCTAssertNotNil(shot.image, page.name)
                    XCTAssertFalse(shot.usedFallback, page.name)
                }
            }
        }
    }

    private static func moveScreens() -> [Screen] {
        final class DemoStore: LedgerStateStoring {
            var saved: LedgerSnapshot?
            func loadSnapshot() -> LedgerSnapshot? { saved }
            func saveSnapshot(_ snapshot: LedgerSnapshot) { saved = snapshot }
        }
        let empty = LedgerViewModel(people: [], initialBalances: [:]).currentSnapshot
        let old = MoveFixture.book(full: false)
        let package = MovePackage(old: old, photos: MoveFixture.photos())
        let first = try! MovePlan.make(package, into: empty)
        var larger = empty
        larger.people = ["小林", "阿泽", "小雨", "云帆"].map { MoveFixture.person($0) }
        for index in 0..<106 { MoveFixture.add(index, to: &larger) }
        larger.people += ["河畔", "晴空", "松子", "飞鱼", "小水", "云朵"].map { MoveFixture.person($0) }
        let largerPlan = try! MovePlan.make(MovePackage(old: larger, photos: MoveFixture.photos()), into: empty)
        var warnings = largerPlan
        warnings.notices = ["有两位朋友同名，已分开保留。", "每月账单的时区有变化。", "河畔果园有一笔小票还没分完。"]
        let again = try! MovePlan.make(package, into: first.result)
        var nearby = empty
        MoveFixture.add(0, to: &nearby, delta: 2)
        let possible = try! MovePlan.make(package, into: nearby)
        var local = empty
        local.people = [MoveFixture.person("白云")]
        local.balanceBasis = [local.people[0].id: .init(usd: 824, rmb: -351)]
        let different = try! MovePlan.make(package, into: local)
        let store = DemoStore()
        store.saved = first.result
        let moved = LedgerViewModel(storage: store)
        try? moved.history.moveImages.prepare(first.images)
        func screen(_ name: String, _ view: some View) -> Screen {
            Screen(name: "move-" + name, content: AnyView(
                ScrollView {
                    view.frame(maxWidth: .infinity, alignment: .leading).padding(Space.xl)
                }.appScreenBackground().migrationPage()
            ))
        }
        func preview(_ name: String, _ plan: MovePlan) -> Screen {
            Screen(name: "move-" + name, content: AnyView(
                ScrollView {
                    MovePreview(plan: plan, include: .constant([])).padding(Space.xl)
                }
                .appScreenBackground().migrationPage()
                .safeAreaInset(edge: .bottom) { MoveCommitButton(plan: plan) {} }
            ))
        }
        return [
            screen("guide", MoveInstructions {}),
            preview("first", first),
            preview("large", largerPlan),
            preview("notices", warnings),
            preview("again", again),
            preview("possible", possible),
            preview("different", different),
            screen("finished", MoveFinished(ledger: moved, plan: first) {}),
            screen("inbox", MoveInbox(ledger: moved))
        ]
    }

    func testMoveScreens() {
        let screens = Self.moveScreens()
        XCTAssertEqual(Set(screens.map(\.name)), Set("move-guide,move-first,move-large,move-notices,move-again,move-possible,move-different,move-finished,move-inbox".components(separatedBy: ",")))
        for screen in screens {
            for style in [UIUserInterfaceStyle.light, .dark] {
                autoreleasepool {
                    let capture = Self.snapshot(screen.content, size: Self.iPhone15, style: style, contentSize: .large)
                    XCTAssertFalse(capture.usedFallback)
                    XCTAssertEqual(capture.image.map(Self.isBlank), false, screen.name)
                }
            }
        }
    }

    private static func historyScreens() -> [Screen] {
        let history = LedgerHistory()
        var book = LedgerViewModel(storage: HistoryTestStore()).currentSnapshot
        history.open(book)
        let now = Date.now
        @discardableResult
        func record(_ origin: HistoryOrigin, _ title: String? = nil, _ mutate: (inout LedgerSnapshot) -> Void) -> HistoryStep {
            let previous = book
            mutate(&book)
            book.retiredFishIDs = []
            history.record(from: previous, to: book, origin: origin, title: title,
                           date: now.addingTimeInterval(Double(history.steps.count * 420)))
            return history.steps.last!
        }
        let member = person("小林", hex: AppTheme.alexHex)
        record(.phone) { $0.people.append(member) }
        let g = HistorySamples.graph(book, name: "楼下面馆", amount: 1500, fish: true)
        record(.fish) { HistorySamples.insert(g, into: &$0) }
        let amount = record(.phone) {
            $0.receipts[0].rawTotalMinor = 1800
            $0.receiptItems[0].amountMinor = 1800
            $0.itemShares[0].amountMinor = 1800
        }
        let split = record(.phone) {
            $0.itemShares[0].amountMinor = 900
            $0.itemShares.append(ItemShare(id: UUID(), receiptItemId: g.receiptItems[0].id,
                                           personId: $0.selfPerson.id, amountMinor: 900, isManualOverride: false))
        }
        record(.phone) {
            $0.settlements.append(Settlement(id: UUID(), fromPersonId: member.id, toPersonId: $0.selfPerson.id,
                                             currency: .usd, amountMinor: 900, date: now, note: nil, createdAt: now))
        }
        record(.recurring) { b in
            HistorySamples.insert(HistorySamples.graph(b, name: "每月水费", amount: 3210), into: &b)
        }
        let batch = record(.migration) { b in
            for i in 1...18 {
                HistorySamples.insert(HistorySamples.graph(b, name: "老街小店 \(i)", amount: 1300 + i * 20), into: &b)
            }
        }
        record(.phone) { b in
            b.pantryProfiles.append(.init(strictKey: "rice", looseKey: "rice", displayName: "米", unitGrams: 500,
                                          nutrition: nil, updatedAt: now))
        }
        record(.phone) { b in
            let line = b.receiptItems.removeLast()
            b.itemShares.removeAll { $0.receiptItemId == line.id }
            b.receipts.removeLast()
        }
        record(.rollback, "撤掉：删了 老街小店 18") { b in
            HistorySamples.insert(HistorySamples.graph(b, name: "老街小店 18", amount: 1660), into: &b)
        }
        let store = HistoryTestStore()
        store.book = book
        let ledger = LedgerViewModel(storage: store, history: history)
        let preview = try! ledger.historyPlan(amount, wholeBook: false)
        func page<V: View>(_ name: String, _ view: V, height: CGFloat? = nil) -> Screen {
            Screen(name: name, content: AnyView(NavigationStack { view }), height: height)
        }
        return [
            page("history", LedgerHistoryView(ledger: ledger), height: 1220),
            page("history-amount", HistoryDetailView(ledger: ledger, step: amount)),
            page("history-split", HistoryDetailView(ledger: ledger, step: split)),
            page("history-migration", HistoryDetailView(ledger: ledger, step: batch), height: 1200),
            page("history-confirm", HistoryConfirmView(ledger: ledger, plan: preview, completed: {})),
            page("history-empty", LedgerHistoryView(ledger: LedgerViewModel())),
            page("receipt-history", ReceiptDetailView(receipt: g.receipt, viewModel: ledger), height: 1200),
            page("receipt-timeline", LedgerHistoryView(ledger: ledger, receiptID: g.receipt.id))
        ]
    }

    #if DEBUG && targetEnvironment(simulator)
    private static func fixture(_ count: Int) -> LedgerViewModel {
        let base = LedgerViewModel(people: [], initialBalances: [:]).currentSnapshot
        let book = FishUIFixture.ledger.sample(base: base, count: count)
        return LedgerViewModel(selfPerson: book.selfPerson, people: Array(book.people.prefix(min(count, 10))),
                               initialBalances: [:], receipts: book.receipts, receiptItems: book.receiptItems,
                               itemShares: book.itemShares)
    }

    func testSyntheticLedgerHasExpectedShapeAndBalances() throws {
        let book = Self.fixture(106)
        XCTAssertEqual(book.people.count, 10)
        XCTAssertTrue(book.people.allSatisfy { (2...3).contains($0.name.count) && $0.name.allSatisfy(\.isUppercase) })
        XCTAssertEqual(book.receipts.count, 106)
        XCTAssertEqual(book.receipts.filter { $0.category == nil }.count, 53)
        XCTAssertEqual(book.receipts.filter { $0.merchantName.isEmpty }.count, 7)
        XCTAssertTrue(book.receipts.allSatisfy { $0.merchantName == $0.merchantName.uppercased() })
        let friend = try XCTUnwrap(book.people.first { $0.name == "AK" })
        XCTAssertEqual(book.balances[friend.id]?.usd, 1_275)
        XCTAssertTrue(LedgerBackup.mismatches(book.currentSnapshot).isEmpty)
        XCTAssertEqual(Self.fixture(1).receipts.count, 1)
    }
    #endif

    private static func additionalScreens() -> [Screen] {
        let book = demoSharedLedger()
        let friend = book.people[0]
        let members = [book.selfPerson] + book.people
        func page(_ name: String, _ view: some View, height: CGFloat = 1100) -> Screen {
            Screen(name: name, content: AnyView(NavigationStack { view }), height: height)
        }
        func sheet(_ name: String, _ view: some View) -> Screen {
            Screen(name: name, content: AnyView(view), height: 1100)
        }
        let draft = ManualShareDraft(item: book.receiptItems[0], person: friend, amountText: "24.27")
        let arrivals = book.receipts.prefix(4).map { receipt in
            FishArrival(id: receipt.id, targetID: nil, kind: .add, name: receipt.merchantName,
                        amountMinor: receipt.rawTotalMinor, currency: receipt.currency, receivedAt: receipt.date)
        }
        var extra: [Screen] = [page("sync-busy", FishSyncContent(ledger: book, waiting: nil, busy: true))]
        #if DEBUG && targetEnvironment(simulator)
        let many = fixture(106)
        extra.append(sheet("ledger-one", LedgerView(viewModel: fixture(1))))
        extra.append(Screen(name: "ledger-many", content: AnyView(LedgerView(viewModel: many)), height: 2250))
        extra.append(page("shops-long", AllReceiptsView(viewModel: many), height: 1550))
        extra.append(page("split-many", SplitMatrixView(
            viewModel: demoSplitMatrixViewModel(ledger: many),
            ledgerViewModel: many, onReceiptSaved: {}
        ), height: 1800))
        #endif
        return extra + [
            page("sync-arrivals", FishArrivalList(ledger: book, recent: arrivals)),
            page("sync-resend", FishSyncContent(ledger: book, waiting: .resend, issue: .declined)),
            page("manual", ManualReceiptEntryView(ledgerViewModel: book, defaultCurrency: .usd, onReceiptSaved: {})),
            page("participants", ParticipantSelectionView(ledgerViewModel: book, onReceiptSaved: {}) { _ in
                demoSplitMatrixViewModel(ledger: book)
            }),
            page("all-receipts", AllReceiptsView(viewModel: book), height: 1450),
            page("overview", SettlementOverviewView(viewModel: book)),
            page("person-active", PersonDetailView(person: friend, viewModel: book)),
            page("sync-pairing", FishSyncContent(ledger: book, waiting: .unpaired, pairingCode: "000 0000 0000")),
            page("sync-connected", FishSyncContent(ledger: book, waiting: nil, aligned: AppDateFormat.timestamp(snapshotNow), current: true)),
            page("sync-error", FishSyncContent(ledger: book, waiting: .offline, issue: .unreachable, aligned: AppDateFormat.timestamp(snapshotNow.addingTimeInterval(-86_400)))),
            sheet("member-add", AddPersonSheet { _, _ in true }),
            sheet("member-edit", EditPersonSheet(person: friend, canDelete: true, onSave: { _, _ in true }, onDelete: { true })),
            sheet("recurring-edit", RecurringBillEditorView(bill: nil, people: members, onSave: { _ in nil }, onDelete: nil)),
            sheet("share-amount", ManualShareAmountSheet(draft: draft, currency: .usd) { _ in true }),
            sheet("ledger-four", LedgerView(viewModel: demoNegativeLedgerViewModel(debt: 126_777))),
            sheet("ledger-five", LedgerView(viewModel: demoNegativeLedgerViewModel(debt: 1_248_950)))
        ]
    }

    private static func screens() -> [Screen] {
        let ledger = demoLedgerViewModel()
        let settings = SettingsViewModel()
        let now = snapshotNow
        return historyScreens() + moveScreens() + additionalScreens() + [
            Screen(name: "record", content: AnyView(
                RecordView(ledgerViewModel: ledger, defaultCurrency: .usd, onReceiptSaved: {})
            )),
            // 录入页「刚记的」那一节只在账本里有小票时出现，
            // 而上面那个 record 用的是空账本——两个状态都得渲。
            Screen(name: "record-recent", content: AnyView(
                RecordView(ledgerViewModel: demoProteinLedgerViewModel(),
                           defaultCurrency: .usd, onReceiptSaved: {})
            )),
            // 待填定期账单和「刚记的」同时出现，空草稿不占位置。
            // record / record-recent 的 demo 都没有 pending 条目，那一行从未进过图。
            Screen(name: "record-pending-recurring", content: AnyView(
                RecordView(ledgerViewModel: demoRecordPendingRecurringLedgerViewModel(),
                           defaultCurrency: .usd, onReceiptSaved: {})
            ), height: 1600),
            Screen(name: "settlement", content: AnyView(
                SettlementSheet(viewModel: SettlementViewModel(currency: .usd, maxAmountMinor: 9850))
            )),
            Screen(name: "sync", content: AnyView(NavigationStack { FishSyncView(ledger: ledger) })),
            Screen(name: "search-empty", content: AnyView(NavigationStack { AllReceiptsView(viewModel: ledger) })),
            Screen(name: "ledger-empty", content: AnyView(LedgerView(viewModel: demoEmptyRecurringLedgerViewModel()))),
            Screen(name: "ledger-long", content: AnyView(LedgerView(viewModel: demoNegativeLedgerViewModel(debt: 98_765_432)))),
            Screen(name: "ledger", content: AnyView(LedgerView(viewModel: ledger))),
            Screen(name: "ledger-recent", content: AnyView(LedgerView(viewModel: demoSharedLedger())), height: 1760),
            // 净额为负：英雄卡走另一条配色分支（浅玫瑰），跟正数那条是两套颜色，
            // 只渲正数等于只测了一半。
            Screen(name: "ledger-negative", content: AnyView(
                LedgerView(viewModel: demoNegativeLedgerViewModel())
            )),
            // 成员详情：余额卡 + 明细列表。它的「明细 + 货币切换」和设置页是同一种
            // 并排行，之前没有快照兜着，坏了也看不见。
            Screen(name: "person", content: AnyView(
                NavigationStack {
                    PersonDetailView(person: ledger.people[0], viewModel: ledger)
                }
            )),
            // 分账网格：看格子里的金额胶囊、顶部人头栏和交互提示那一行。
            Screen(name: "split", content: AnyView(
                SplitMatrixView(
                    viewModel: demoSplitMatrixViewModel(ledger: ledger),
                    ledgerViewModel: ledger,
                    onReceiptSaved: {}
                )
            )),
            Screen(name: "stats", content: AnyView(
                SpendStatsView(viewModel: ledger, settingsViewModel: settings, now: now)
            )),
            // 统计页切到冰箱——走 SpendStatsView 的 `if section == .fridge`，
            // 标签栏净空也在。现有 `fridge` 用例直接渲 FridgeView，绕开了这层。
            Screen(name: "stats-fridge", content: AnyView(
                SpendStatsView(
                    viewModel: demoProteinLedgerViewModel(),
                    settingsViewModel: SettingsViewModel(),
                    initialSection: .fridge,
                    now: now
                )
            ), height: 2600),
            // 首屏 852pt（3x = 2556px）只装得下英雄面板 + DeepSeek 卡。
            // 再往下的偏好、月度预算、成员、商品档案、定期账单、数据备份、关于
            // 一直都在折线以下——这次加定期账单之前，那些区块就从未进过 settings 图。
            // 默认字号整页大约 1700–1900pt；2600 把页脚也收进来，ax5 底部仍可能被裁。
            Screen(name: "settings", content: AnyView(
                SettingsView(viewModel: settings, ledgerViewModel: ledger)
            ), height: 2600),
            // 商品档案：缺口列表（按花费排序）+ 已填列表。手点不到的状态——
            // 得先有小票才有缺口，所以拿一份带真实小票行的账本来渲。
            Screen(name: "pantry", content: AnyView(
                PantryProfileView(ledgerViewModel: demoPantryLedgerViewModel())
            ), height: 1400),
            // 档案填写表单。两个用例分别是「按重量卖的」（只问营养）和
            // 「包装商品」（还要问每件净含量），盯的是输入框有没有被标题挤没。
            Screen(name: "pantry-edit-weighed", content: AnyView(
                PantryProfileEditSheet(
                    target: .init(id: "k", strictKey: "BEEF BANANA SHANK", looseKey: "BEEF SHANK",
                                  displayName: "牛香蕉腱", packSize: nil, missing: [.nutrition],
                                  existing: nil),
                    onSave: { _ in }, onDelete: {}
                )
            ), height: 900),
            Screen(name: "pantry-edit-packaged", content: AnyView(
                PantryProfileEditSheet(
                    target: .init(id: "k2", strictKey: "HAVISTA SOY TOFU", looseKey: "TOFU",
                                  displayName: "豆腐切片", packSize: nil, missing: [.grams, .nutrition],
                                  existing: nil),
                    onSave: { _ in }, onDelete: {}
                )
            ), height: 900),
            // 定期账单管理：跟商品档案一样是设置里推出来的 sheet，直接渲内容页。
            // 三条要同时在：固定金额、浮动（金额栏空着）、暂停。
            Screen(name: "recurring-bills", content: AnyView(
                RecurringBillsView(ledgerViewModel: demoRecurringBillsLedgerViewModel())
            ), height: 1100),
            Screen(name: "recurring-bills-empty", content: AnyView(
                RecurringBillsView(ledgerViewModel: demoEmptyRecurringLedgerViewModel())
            ), height: 900),
            Screen(name: "recurring-pending", content: AnyView(
                NavigationStack {
                    PendingRecurringAmountsView(ledgerViewModel: demoRecurringPendingLedgerViewModel())
                }
            ), height: 1000),
            // 冰箱整页：八周蛋白质账本。手点不到这个状态。
            // 画布保持 2200pt——@3x 不能再加高。
            Screen(name: "fridge", content: AnyView(
                ScrollView {
                    FridgeView(
                        viewModel: demoProteinLedgerViewModel(),
                        now: now
                    )
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                }
                .appScreenBackground()
            ), height: 2200),
            // 小 demo：容易坏 / 不容易坏 / 已吃完 三段同时有内容。
            Screen(name: "fridge-urgency", content: AnyView(
                ScrollView {
                    FridgeView(
                        viewModel: demoUrgencyLedgerViewModel(),
                        now: now
                    )
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                }
                .appScreenBackground()
            ), height: 2200),
            // 八周账本：容易坏（肉/菜）和不容易坏（米/可乐）同时在，底下有已吃完。
            Screen(name: "fridge-urgency-weeks", content: AnyView(
                ScrollView {
                    FridgeView(
                        viewModel: demoProteinLedgerViewModel(),
                        now: now
                    )
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                }
                .appScreenBackground()
            ), height: 2200),
            // 结局浮层：压在库存列表上的卡片 + 背景虚化。两个用例分别是
            // 「吃完了」（滑杆收着）和「扔了一些」（滑杆展开）。
            Screen(name: "outcome-panel", content: AnyView(
                ZStack {
                    ScrollView {
                        FridgeView(viewModel: demoProteinLedgerViewModel(), now: now)
                            .padding(.horizontal, 24)
                    }
                    .appScreenBackground()
                    StockOutcomePanel(batch: demoStockBatch(wasted: 0), onSave: { _ in }, onClear: {})
                }
            ), height: 900),
            Screen(name: "outcome-panel-wasted", content: AnyView(
                ZStack {
                    ScrollView {
                        FridgeView(viewModel: demoProteinLedgerViewModel(), now: now)
                            .padding(.horizontal, 24)
                    }
                    .appScreenBackground()
                    StockOutcomePanel(batch: demoStockBatch(wasted: 0.35), onSave: { _ in }, onClear: {})
                }
            ), height: 900),
            // 蛋白质趋势卡：得有好几周的买菜记录 + 填好的档案才画得出来，
            // 手点根本到不了这个状态。
            Screen(name: "stats-protein", content: AnyView(
                SpendStatsView(
                    viewModel: demoProteinLedgerViewModel(),
                    settingsViewModel: SettingsViewModel(),
                    now: now
                )
            ), height: 3000),
            // 月度预算卡：周视图 + 没设预算时整张卡不出现，以前的 stats 图从未渲过它。
            // 三种状态分开拍。主场景是「实际未超、预计会超」——$1680+$1850 对 $2000。
            Screen(name: "stats-budget", content: AnyView(
                SpendStatsView(
                    viewModel: demoBudgetLedgerViewModel(),
                    settingsViewModel: snapshotSettings(usdBudgetMinor: 200_000),
                    initialPeriod: .month,
                    now: now
                )
            ), height: 2000),
            Screen(name: "stats-budget-ok", content: AnyView(
                SpendStatsView(
                    viewModel: demoBudgetLedgerViewModel(),
                    settingsViewModel: snapshotSettings(usdBudgetMinor: 400_000),
                    initialPeriod: .month,
                    now: now
                )
            ), height: 2000),
            Screen(name: "stats-budget-over", content: AnyView(
                SpendStatsView(
                    viewModel: demoBudgetLedgerViewModel(),
                    settingsViewModel: snapshotSettings(usdBudgetMinor: 120_000),
                    initialPeriod: .month,
                    now: now
                )
            ), height: 2000),
            // 高画布：无障碍字号下光是标题加小票卡片就撑满一屏，项目行全在折线以下，
            // 只截首屏根本看不到要查的那几行。
            Screen(name: "review", content: AnyView(
                ReceiptReviewView(
                    viewModel: ReceiptReviewViewModel(parsedReceipt: demoParsedReceipt()),
                    ledgerViewModel: ledger,
                    source: .photo,
                    onReceiptSaved: {}
                )
            ), height: 3_400),
            // 未归类金额行：那一段只有 OCR 漏认时才出现，之前一直没进快照。
            Screen(name: "review-unassigned", content: AnyView(
                ReceiptReviewView(
                    viewModel: ReceiptReviewViewModel(parsedReceipt: demoUnassignedReceipt()),
                    ledgerViewModel: ledger,
                    source: .photo,
                    onReceiptSaved: {}
                )
            ), height: 3_400),
            // 餐厅票 + 已选 20% 小费：看小费卡片选中态、算式行和实付合计。
            Screen(name: "review-tip", content: AnyView(
                ReceiptReviewView(
                    viewModel: demoRestaurantReviewViewModel(),
                    ledgerViewModel: ledger,
                    source: .photo,
                    onReceiptSaved: {}
                )
            ), height: 3_400),
            // 同一张票走"按金额"：直接给 $20。
            Screen(name: "review-tip-amount", content: AnyView(
                ReceiptReviewView(
                    viewModel: demoRestaurantReviewViewModel(flatTipMinor: 2_000),
                    ledgerViewModel: ledger,
                    source: .photo,
                    onReceiptSaved: {}
                )
            ), height: 3_400),
            // 分账页 + 按历史预填：看提示条、"按上次"标签，以及被预填的那两行。
            Screen(name: "split-prefill", content: AnyView(
                SplitMatrixView(
                    viewModel: demoPrefilledSplitViewModel(ledger: ledger),
                    ledgerViewModel: ledger,
                    onReceiptSaved: {}
                )
            ), height: 1_900),
        ]
    }

    // MARK: - 样例数据

    /// `createdAt` 必须各不相同：`SplitAllocator.equalSplit` 按 createdAt 排序、
    /// createdAt 相同就退到比 `id.uuidString`，而这里的 id 每次跑都是新随机 UUID。
    /// 于是奇数分的那一分钱（$5.99 分两个人）每次落到不同的人头上，同一份代码连拍
    /// 两张图都对不上，白白污染前后对比。真机上每个人的 createdAt 本来就不一样。
    private static func person(_ name: String, hex: String, isSelf: Bool = false, order: Int = 0) -> Person {
        Person(
            id: UUID(),
            name: name,
            themeColorHex: hex,
            isSelf: isSelf,
            createdAt: Date(timeIntervalSince1970: TimeInterval(order))
        )
    }

    /// 固定房租 + 浮动水电 + 暂停的订阅。起始日走当地正午，跟调度器一致。
    private static func demoRecurringBillsLedgerViewModel() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        let ledger = LedgerViewModel(selfPerson: me, people: [], initialBalances: [:])
        let start = pacificNoon(2025, 1, 1)
        func template(
            id: String,
            name: String,
            amountMinor: Int?,
            anchorDay: Int,
            isPaused: Bool
        ) -> RecurringBill {
            RecurringBill(
                id: UUID(uuidString: id)!,
                displayName: name,
                currency: .usd,
                payerPersonId: me.id,
                category: .home,
                amountMinor: amountMinor,
                schedule: .monthly(every: 1, anchorDay: anchorDay),
                startDate: start,
                endDate: nil,
                isPaused: isPaused,
                lastGeneratedOccurrence: start,
                note: nil,
                createdAt: start
            )
        }
        ledger.upsertRecurringBill(template(
            id: "00000000-0000-0000-0000-0000000000A1",
            name: "房租",
            amountMinor: 185_000,
            anchorDay: 1,
            isPaused: false
        ))
        ledger.upsertRecurringBill(template(
            id: "00000000-0000-0000-0000-0000000000A2",
            name: "水电",
            amountMinor: nil,
            anchorDay: 15,
            isPaused: false
        ))
        ledger.upsertRecurringBill(template(
            id: "00000000-0000-0000-0000-0000000000A3",
            name: "DoorDash",
            amountMinor: 1_299,
            anchorDay: 8,
            isPaused: true
        ))
        return ledger
    }

    private static func demoEmptyRecurringLedgerViewModel() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        return LedgerViewModel(selfPerson: me, people: [], initialBalances: [:])
    }

    /// 两条待填：日期必须来自调度器（当地正午），金额框必须是空的。
    private static func demoRecurringPendingLedgerViewModel() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        let waterId = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
        let netId = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!
        let calendar = pacificCalendar
        let horizon = pacificNoon(2025, 2, 15)

        func floating(_ id: UUID, name: String, startDate: Date) -> RecurringBill {
            RecurringBill(
                id: id,
                displayName: name,
                currency: .usd,
                payerPersonId: me.id,
                category: .home,
                amountMinor: nil,
                schedule: .monthly(every: 1, anchorDay: 15),
                startDate: startDate,
                endDate: nil,
                isPaused: false,
                lastGeneratedOccurrence: nil,
                note: nil,
                createdAt: startDate
            )
        }

        let water = floating(waterId, name: "水电", startDate: pacificNoon(2025, 1, 15))
        let net = floating(netId, name: "网费", startDate: pacificNoon(2025, 2, 15))
        let waterOccurrence = RecurringBillScheduler.occurrences(
            of: water, upTo: horizon, calendar: calendar
        ).first!
        let netOccurrence = RecurringBillScheduler.occurrences(
            of: net, upTo: horizon, calendar: calendar
        ).first!

        var storedWater = water
        storedWater.lastGeneratedOccurrence = waterOccurrence
        var storedNet = net
        storedNet.lastGeneratedOccurrence = netOccurrence

        let ledger = LedgerViewModel(selfPerson: me, people: [], initialBalances: [:])
        ledger.replaceLedger(with: LedgerSnapshot(
            selfPerson: me,
            people: [],
            balanceBasis: [:],
            settlements: [],
            receipts: [],
            receiptItems: [],
            itemShares: [],
            recurringBills: [storedWater, storedNet],
            pendingRecurringAmountEntries: [
                PendingRecurringAmountEntry(
                    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!,
                    billId: waterId,
                    occurrence: waterOccurrence
                ),
                PendingRecurringAmountEntry(
                    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!,
                    billId: netId,
                    occurrence: netOccurrence
                )
            ]
        ))
        return ledger
    }

    /// 录入页底部三样同屏：浮动待填 + 空草稿 + 刚记的小票。
    /// 待填日期走调度器当地正午，跟 `demoRecurringPendingLedgerViewModel` 同一套。
    private static func demoRecordPendingRecurringLedgerViewModel() -> LedgerViewModel {
        let ledger = demoProteinLedgerViewModel()
        let me = ledger.selfPerson
        let waterId = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
        let netId = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!
        let calendar = pacificCalendar
        let horizon = pacificNoon(2025, 2, 15)

        func floating(_ id: UUID, name: String, startDate: Date) -> RecurringBill {
            RecurringBill(
                id: id,
                displayName: name,
                currency: .usd,
                payerPersonId: me.id,
                category: .home,
                amountMinor: nil,
                schedule: .monthly(every: 1, anchorDay: 15),
                startDate: startDate,
                endDate: nil,
                isPaused: false,
                lastGeneratedOccurrence: nil,
                note: nil,
                createdAt: startDate
            )
        }

        let water = floating(waterId, name: "水电", startDate: pacificNoon(2025, 1, 15))
        let net = floating(netId, name: "网费", startDate: pacificNoon(2025, 2, 15))
        let waterOccurrence = RecurringBillScheduler.occurrences(
            of: water, upTo: horizon, calendar: calendar
        ).first!
        let netOccurrence = RecurringBillScheduler.occurrences(
            of: net, upTo: horizon, calendar: calendar
        ).first!

        var storedWater = water
        storedWater.lastGeneratedOccurrence = waterOccurrence
        var storedNet = net
        storedNet.lastGeneratedOccurrence = netOccurrence

        var snapshot = ledger.currentSnapshot
        snapshot.recurringBills = [storedWater, storedNet]
        snapshot.pendingRecurringAmountEntries = [
            PendingRecurringAmountEntry(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!,
                billId: waterId,
                occurrence: waterOccurrence
            ),
            PendingRecurringAmountEntry(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!,
                billId: netId,
                occurrence: netOccurrence
            )
        ]
        ledger.replaceLedger(with: snapshot)
        return ledger
    }

    private static var pacificCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private static func pacificNoon(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.calendar = pacificCalendar
        components.timeZone = pacificCalendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return pacificCalendar.date(from: components)!
    }

    /// 快照的「现在」。写死，避免生活成本天数、冰箱时间轴「今天」、
    /// 「刚记的」日期隔天漂一次。选验收撞见 52→53 那天的洛杉矶正午，
    /// 跟调度器 fixture 同一套日历。
    private static let snapshotNow = pacificNoon(2026, 9, 3)

    private static func snapshotDate(daysOffset: Int) -> Date {
        pacificCalendar.date(byAdding: .day, value: daysOffset, to: snapshotNow) ?? snapshotNow
    }

    /// 带小票的账本，专供商品档案页——那个界面的内容全是从小票行算出来的缺口，
    /// 空账本只能渲出空态。商品行文本取自真实小票的 composed rows。
    private static func demoPantryLedgerViewModel() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        let receiptId = UUID()
        let receipt = Receipt(
            id: receiptId, merchantName: "99 Ranch Market #208", date: snapshotNow,
            currency: .usd, payerPersonId: me.id, source: .photo,
            rawTotalMinor: 9647, taxMinor: 0, tipMinor: 0, discountMinor: 0,
            rawOCRLayout: nil, createdAt: snapshotNow, updatedAt: snapshotNow
        )
        // name 是 DeepSeek 翻译过的中文，sourceLine 是原始英文行——线上就是这个组合，
        // 拿原文当名字渲会把界面渲得比实际难看。
        func line(_ name: String, _ sourceLine: String, _ amount: Int, weight: PackSize? = nil) -> ReceiptItem {
            ReceiptItem(id: UUID(), receiptId: receiptId, name: name, quantity: 1,
                        amountMinor: amount, sourceLineReference: sourceLine, weight: weight)
        }
        let items = [
            line("牛香蕉腱", "BEEF BANANA SHANK $35.40 F", 3540, weight: PackSize(value: 2.1, unit: .lb)),
            line("牛香蕉腱", "BEEF BANANA SHANK $28.27 F", 2827),
            line("带骨烤肉", "MEAT ROAST-BONE $9.63 F", 963),
            line("冷冻奶油鸡汤", "FROZEN CRM-CKSN CRM $6.99 F", 699),
            line("豆腐切片", "TOFU SLICES RG $5.49 F", 549),
            line("熟食卷五福", "DELI ROLL FIVE F $5.49 F", 549),
            line("全脂牛奶", "MILK 1 GAL", 429),
            line("菠菜", "SPINACH 1.29", 129),
            line("香菜", "CILANTRO 0,49", 49),
        ]
        let ledger = LedgerViewModel(
            selfPerson: me, people: [], initialBalances: [:],
            receipts: [receipt], receiptItems: items
        )
        // 填好一条，让「已填」那一节也有东西可看。
        let tofuKey = PantryItemKeyBuilder.make(sourceLine: "TOFU SLICES RG $5.49 F", fallbackName: "")
        ledger.upsertPantryProfile(PantryProfile(
            strictKey: tofuKey.strict, looseKey: tofuKey.loose, displayName: "豆腐切片",
            unitGrams: 397, nutrition: PantryNutrition(proteinGramsPer100g: 8.1, kcalPer100g: 76)
        ))
        return ledger
    }

    /// 八周的买菜记录 + 填好的档案，专供蛋白质趋势卡。
    /// 鸡胸每周买、牛腱两周一次、米四周一次——低频商品正是让单周数字乱跳、
    /// 需要滚动平均的原因，图上要能看出这个对比。
    /// 结局浮层用的一批货。带上确认记录才能看到「撤销」那一行。
    private static func demoStockBatch(wasted: Decimal) -> PantryStockBatch {
        let id = UUID()
        let purchased = snapshotDate(daysOffset: -6)
        return PantryStockBatch(
            id: id, key: "SPINACH", displayName: "菠菜",
            purchasedAt: purchased, grams: 454, amountMinor: 129,
            projectedFinishAt: snapshotDate(daysOffset: 1),
            record: PantryStockRecord(receiptItemId: id, finishedAt: snapshotNow, wastedFraction: wasted),
            state: .confirmed
        )
    }

    private static func demoProteinLedgerViewModel() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        var groceryItemIdsByWeek: [Int: [UUID]] = [:]
        func visit(weeksAgo: Int, category: ReceiptCategory, lines: [(String, String, Int, PackSize?)]) {
            let date = snapshotDate(daysOffset: -(weeksAgo * 7 + 1))
            let id = UUID()
            receipts.append(Receipt(
                id: id, merchantName: category == .dining ? "Pho 99" : "99 Ranch Market #208",
                date: date, currency: .usd, payerPersonId: me.id, source: .photo,
                rawTotalMinor: lines.reduce(0) { $0 + $1.2 }, taxMinor: 0, tipMinor: 0,
                discountMinor: 0, rawOCRLayout: nil, createdAt: date, updatedAt: date,
                category: category
            ))
            for (name, sourceLine, amount, weight) in lines {
                let itemId = UUID()
                items.append(ReceiptItem(id: itemId, receiptId: id, name: name, quantity: 1,
                                         amountMinor: amount, sourceLineReference: sourceLine,
                                         weight: weight))
                if category == .groceries, name != "大米" {
                    groceryItemIdsByWeek[weeksAgo, default: []].append(itemId)
                }
            }
        }

        for week in 0..<8 {
            var lines: [(String, String, Int, PackSize?)] = [
                ("鸡胸肉", "KS CHKN BRST", 1299, PackSize(value: 3, unit: .lb)),
                ("菠菜", "SPINACH 1.29", 129, nil),
            ]
            if week == 0 {
                lines.append(("可乐", "COCA COLA 12PK", 599, nil))
            }
            if week % 2 == 0 {
                lines.append(("牛香蕉腱", "BEEF BANANA SHANK", 2827, PackSize(value: 2.1, unit: .lb)))
            }
            if week % 4 == 1 {
                lines.append(("大米", "RICE 5 LB", 1499, nil))
            }
            visit(weeksAgo: week, category: .groceries, lines: lines)
            if week == 1 || week == 2 {
                visit(weeksAgo: week, category: .dining, lines: [("越南粉", "PHO TAI", 1650, nil)])
            }
        }

        // 统计页算的是「我那份」，没有分账记录就全是 0——
        // 之前这个用例渲出来满屏 $0.00，等于什么都没测到。
        // 单人账本的语义就是每项全归自己。
        let shares = items.map {
            ItemShare(id: UUID(), receiptItemId: $0.id, personId: me.id,
                      amountMinor: $0.amountMinor, isManualOverride: false)
        }
        // 已完成：上次入账（week 0 = Sep 2）之后确认的两条能看见；
        // 更早确认的收成「另有 N 样」。week 1 留给「该吃了」。
        var stockRecords: [PantryStockRecord] = []
        if let recent = groceryItemIdsByWeek[3] {
            for (offset, itemId) in recent.prefix(2).enumerated() {
                stockRecords.append(PantryStockRecord(
                    receiptItemId: itemId,
                    finishedAt: snapshotDate(daysOffset: -(offset + 1)),
                    updatedAt: snapshotDate(daysOffset: -offset)
                ))
            }
        }
        for week in 5...7 {
            for itemId in groceryItemIdsByWeek[week] ?? [] {
                stockRecords.append(PantryStockRecord(
                    receiptItemId: itemId,
                    finishedAt: snapshotDate(daysOffset: -(week * 7)),
                    updatedAt: snapshotDate(daysOffset: -20)
                ))
            }
        }
        let ledger = LedgerViewModel(
            selfPerson: me, people: [], initialBalances: [:],
            receipts: receipts, receiptItems: items, itemShares: shares,
            pantryStockRecords: stockRecords
        )
        func profile(_ sourceLine: String, _ name: String, protein: Decimal, unitGrams: Decimal? = nil) {
            let key = PantryItemKeyBuilder.make(sourceLine: sourceLine, fallbackName: "")
            ledger.upsertPantryProfile(PantryProfile(
                strictKey: key.strict, looseKey: key.loose, displayName: name,
                unitGrams: unitGrams, nutrition: PantryNutrition(proteinGramsPer100g: protein)
            ))
        }
        profile("KS CHKN BRST", "鸡胸肉", protein: 22.5)
        profile("BEEF BANANA SHANK", "牛香蕉腱", protein: 21.6)
        // 菠菜和米故意不填——好让覆盖率不是 100%，看看那行提示长什么样。
        return ledger
    }

    /// 紧迫度列表专用：容易坏 / 不容易坏 / 已吃完 三段同时有行。
    /// now = 2026-09-03。每样只买够算出分组的次数，避免蛋白质那套八周账本
    /// 把「容易坏」堆成一长串、把另外两段挤出画面。
    private static func demoUrgencyLedgerViewModel() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        @discardableResult
        func add(daysOffset: Int, lines: [(String, String, Int)]) -> [UUID] {
            let date = snapshotDate(daysOffset: daysOffset)
            let id = UUID()
            receipts.append(Receipt(
                id: id, merchantName: "99 Ranch Market #208", date: date,
                currency: .usd, payerPersonId: me.id, source: .photo,
                rawTotalMinor: lines.reduce(0) { $0 + $1.2 }, taxMinor: 0, tipMinor: 0,
                discountMinor: 0, rawOCRLayout: nil, createdAt: date, updatedAt: date,
                category: .groceries
            ))
            return lines.map { name, sourceLine, amount in
                let itemId = UUID()
                items.append(ReceiptItem(
                    id: itemId, receiptId: id, name: name, quantity: 1,
                    amountMinor: amount, sourceLineReference: sourceLine
                ))
                return itemId
            }
        }
        // 菠菜 Aug 28，保质期 5 天 → 超了 1 天（该吃了，标「估」）
        add(daysOffset: -6, lines: [("菠菜", "SPINACH 1.29", 129)])
        // 牛奶 Aug 29 + Sep 1，间隔 3 天短于保质期 7 → 复购节奏，不标「估」
        add(daysOffset: -5, lines: [("牛奶", "MILK 1 GAL", 399)])
        add(daysOffset: -2, lines: [
            ("鸡胸肉", "KS CHKN BRST", 1299), // Sep 1，保质期 3 天 → 还能放 1 天
            ("牛奶", "MILK 1 GAL", 429),
        ])
        add(daysOffset: -3, lines: [
            ("鸡蛋", "EGGS DOZEN", 599),     // Aug 31，保质期 28 天 → 奶蛋，还早
            ("大米", "RICE 5 LB", 1499),     // 主食：不标天数
            ("可乐", "COCA COLA 12PK", 599), // 饮料：不标天数
            ("酱油", "SOY SAUCE", 329),      // 调料：不标天数
            ("未知胶囊", "AHCC 60CT", 1999), // 词表落空 → 其他
        ])
        // 豆腐 Aug 24，Sep 2 确认吃完——上次入账是 Sep 1，应出现在已完成。
        let tofuId = add(daysOffset: -10, lines: [("豆腐", "FIRM TOFU", 299)]).first
        let olderTofu = add(daysOffset: -18, lines: [("豆腐", "FIRM TOFU", 279)]).first
        let shares = items.map {
            ItemShare(id: UUID(), receiptItemId: $0.id, personId: me.id,
                      amountMinor: $0.amountMinor, isManualOverride: false)
        }
        var stockRecords: [PantryStockRecord] = []
        if let tofuId {
            stockRecords.append(PantryStockRecord(
                receiptItemId: tofuId,
                finishedAt: snapshotDate(daysOffset: -1),
                updatedAt: snapshotDate(daysOffset: -1)
            ))
        }
        if let olderTofu {
            stockRecords.append(PantryStockRecord(
                receiptItemId: olderTofu,
                finishedAt: snapshotDate(daysOffset: -16),
                updatedAt: snapshotDate(daysOffset: -16)
            ))
        }
        return LedgerViewModel(
            selfPerson: me, people: [], initialBalances: [:],
            receipts: receipts, receiptItems: items, itemShares: shares,
            pantryStockRecords: stockRecords
        )
    }

    /// 我欠别人更多的账本，专供英雄卡负数配色。
    private static func demoNegativeLedgerViewModel(debt: Int = 4210) -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        let alex = person("Alex", hex: AppTheme.alexHex, order: 1)
        let mia = person("Mia", hex: AppTheme.miaHex, order: 2)
        return LedgerViewModel(
            selfPerson: me,
            people: [alex, mia],
            initialBalances: [
                alex.id: .init(usd: -debt, rmb: 0),
                mia.id: .init(usd: 900, rmb: 0),
            ]
        )
    }

    private static func demoSharedLedger() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        let friends = ["阿梨", "小川", "安安", "林澈"].enumerated().map { i, name in
            person(name, hex: AppTheme.personColorPalette[i + 1], order: i + 1)
        }
        let visits: [(String, ReceiptCategory, Int, Int, Int, Bool)] = [
            ("海风生鲜", .groceries, 4854, 2, 0, true),
            ("小巷面馆", .dining, 2960, 2, 1, false),
            ("蓝湾停车场", .transport, 1200, 2, 2, true),
            ("星屿影院", .entertainment, 3600, 1, 2, true),
            ("一朵云咖啡", .dining, 1370, 1, 3, false),
            ("晚潮火锅", .dining, 8820, 1, 0, true),
            ("岸边超市", .groceries, 3240, 0, 1, true),
            ("松果家居", .home, 5630, 0, 1, false)
        ]
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        var shares: [ItemShare] = []
        for (i, visit) in visits.enumerated() {
            let (name, category, total, day, index, paidByMe) = visit
            let date = pacificNoon(2026, 9, 1).addingTimeInterval(Double(day - 1) * 86400)
            let created = date.addingTimeInterval(-Double(i) * 600)
            let friend = friends[index]
            let id = UUID()
            receipts.append(Receipt(id: id, merchantName: name, date: date, currency: .usd,
                                    payerPersonId: paidByMe ? me.id : friend.id, source: .photo,
                                    rawTotalMinor: total, taxMinor: 0, tipMinor: 0, discountMinor: 0,
                                    rawOCRLayout: nil, createdAt: created, updatedAt: created, category: category))
            let item = ReceiptItem(id: UUID(), receiptId: id, name: name, quantity: 1,
                                   amountMinor: total, sourceLineReference: nil)
            items.append(item)
            for member in [me, friend] {
                shares.append(ItemShare(id: UUID(), receiptItemId: item.id, personId: member.id,
                                        amountMinor: total / 2, isManualOverride: false))
            }
        }
        return LedgerViewModel(selfPerson: me, people: friends, initialBalances: [:],
                               receipts: receipts, receiptItems: items, itemShares: shares)
    }

    private static func demoLedgerViewModel() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        let alex = person("Alex", hex: AppTheme.alexHex, order: 1)
        let mia = person("Mia", hex: AppTheme.miaHex, order: 2)
        let ben = person("Ben Longnameson", hex: AppTheme.benHex, order: 3)

        return LedgerViewModel(
            selfPerson: me,
            people: [alex, mia, ben],
            initialBalances: [
                alex.id: .init(usd: 2630, rmb: 0),
                mia.id: .init(usd: -1240, rmb: 0),
                ben.id: .init(usd: 0, rmb: 8800),
            ]
        )
    }

    private static func demoParsedReceipt() -> ParsedReceipt {
        ParsedReceipt(
            merchantName: "HAWAII SUPERMARKET",
            dateISO8601: "2026-07-18",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "KK 钠盐酱油", quantity: 1, amountMinor: 399, sourceLine: "KK SODIUM SOY SAUCE 3.99 A"),
                ParsedReceiptItem(name: "日本面条", quantity: 1, amountMinor: 699, sourceLine: "JAPAN NO0DLE 25.39 OZ 6.99"),
                ParsedReceiptItem(name: "一个名字特别长的商品用来测试截断行为", quantity: 1, amountMinor: 359, sourceLine: "A VERY LONG PRODUCT NAME 3.59"),
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 1457,
            unassignedAmountLines: []
        )
    }

    /// 带「未归类金额行」的票。这一段平时被 demo 数据绕过去，界面坏了也看不见——
    /// 那几行是 OCR 认出金额但没认出项目时的兜底入口，真机上很常见。
    private static func demoUnassignedReceipt() -> ParsedReceipt {
        ParsedReceipt(
            merchantName: "COSTCO WHOLESALE",
            dateISO8601: "2026-07-22",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "厨房纸", quantity: 1, amountMinor: 2199, sourceLine: "KS PAPER TOWEL 21.99"),
            ],
            taxMinor: 0,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 4498,
            unassignedAmountLines: [
                "E 1234567 ORGANIC WHOLE MILK 2GAL 8.99",
                "TPD/1234567 3.00-",
                "SUBTOTAL 44.98",
            ]
        )
    }

    private static func demoSplitMatrixViewModel(ledger: LedgerViewModel) -> SplitMatrixViewModel {
        let receiptId = UUID()
        let items = [
            ("刺身拼盘", 4_200), ("天妇罗乌冬", 2_400), ("生啤", 1_800), ("茶碗蒸", 900)
        ].map { name, amountMinor in
            ReceiptItem(
                id: UUID(),
                receiptId: receiptId,
                name: name,
                quantity: 1,
                amountMinor: amountMinor,
                sourceLineReference: name
            )
        }
        return SplitMatrixViewModel(
            items: items,
            people: [ledger.selfPerson] + ledger.people,
            currency: .usd
        )
    }

    /// 传 flatTipMinor 就走"按金额"，否则走 20% 的"按比例"。
    private static func demoRestaurantReviewViewModel(flatTipMinor: Int? = nil) -> ReceiptReviewViewModel {
        let viewModel = ReceiptReviewViewModel(parsedReceipt: ParsedReceipt(
            merchantName: "SUSHI GEN",
            dateISO8601: "2026-07-20",
            currency: .usd,
            items: [
                ParsedReceiptItem(name: "刺身拼盘", quantity: 1, amountMinor: 4_200, sourceLine: "SASHIMI DELUXE 42.00"),
                ParsedReceiptItem(name: "天妇罗乌冬", quantity: 1, amountMinor: 2_400, sourceLine: "TEMPURA UDON 24.00"),
                ParsedReceiptItem(name: "生啤", quantity: 2, amountMinor: 1_800, sourceLine: "DRAFT BEER 2 @ 9.00 18.00"),
            ],
            taxMinor: 774,
            tipMinor: 0,
            discountMinor: 0,
            totalMinor: 9_174,
            unassignedAmountLines: [],
            category: .dining
        ))
        if let flatTipMinor {
            viewModel.selectTipAmount(flatTipMinor)
        } else {
            viewModel.selectTipBasisPoints(2_000)
        }
        return viewModel
    }

    /// 每周固定采购：咖啡一直记在我头上、猫粮一直是 Alex 的、其余两人分。
    /// 历史直接拼出来，不落库，免得快照工具污染宿主 App 的存档。
    private static func demoPrefilledSplitViewModel(ledger: LedgerViewModel) -> SplitMatrixViewModel {
        let me = ledger.selfPerson
        let alex = ledger.people[0]
        let habits: [(name: String, amountMinor: Int, owners: [Person])] = [
            ("手冲咖啡豆", 1_299, [me]),
            ("猫粮", 2_450, [alex]),
            ("鸡蛋", 599, [me, alex]),
        ]
        var receipts: [Receipt] = []
        var items: [ReceiptItem] = []
        var shares: [ItemShare] = []
        for weeksAgo in 1...2 {
            let receiptId = UUID()
            let date = Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(-Double(weeksAgo) * 7 * 86_400)
            receipts.append(
                Receipt(
                    id: receiptId, merchantName: "TRADER JOE'S", date: date, currency: .usd,
                    payerPersonId: me.id, source: .photo,
                    rawTotalMinor: habits.reduce(0) { $0 + $1.amountMinor },
                    taxMinor: 0, tipMinor: 0, discountMinor: 0, rawOCRLayout: nil,
                    createdAt: date, updatedAt: date
                )
            )
            for habit in habits {
                let item = ReceiptItem(
                    id: UUID(), receiptId: receiptId, name: habit.name, quantity: 1,
                    amountMinor: habit.amountMinor, sourceLineReference: nil
                )
                items.append(item)
                shares.append(contentsOf: SplitAllocator.equalSplit(itemId: item.id, amountMinor: habit.amountMinor, people: habit.owners))
            }
        }

        return SplitMatrixViewModel(
            parsedReceipt: ParsedReceipt(
                merchantName: "TRADER JOE'S",
                dateISO8601: "2026-07-25",
                currency: .usd,
                items: [
                    ParsedReceiptItem(name: "手冲咖啡豆", quantity: 1, amountMinor: 1_349, sourceLine: "POUR OVER COFFEE 13.49"),
                    ParsedReceiptItem(name: "猫粮", quantity: 1, amountMinor: 2_450, sourceLine: "CAT FOOD 24.50"),
                    ParsedReceiptItem(name: "鸡蛋", quantity: 1, amountMinor: 599, sourceLine: "EGGS DOZEN 5.99"),
                    ParsedReceiptItem(name: "头一回买的希腊酸奶", quantity: 1, amountMinor: 749, sourceLine: "GREEK YOGURT 7.49"),
                ],
                taxMinor: 0,
                tipMinor: 0,
                discountMinor: 0,
                totalMinor: 5_147,
                unassignedAmountLines: []
            ),
            payer: me,
            people: [me, alex],
            source: .photo,
            defaultParticipants: [me, alex],
            history: SplitHistory(receipts: receipts, items: items, shares: shares)
        )
    }

    /// 本月已花 $1,680，房租 15 号还有 $1,850 没发生，水电 1 号待填。
    /// 预算卡的「接近上限 / 已超支」共用这本账，只换预算数字。
    private static func demoBudgetLedgerViewModel() -> LedgerViewModel {
        let me = person("我", hex: AppTheme.primaryHex, isSelf: true, order: 0)
        let groceryId = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
        let diningId = UUID(uuidString: "00000000-0000-0000-0000-0000000000D2")!
        let groceryItemId = UUID(uuidString: "00000000-0000-0000-0000-0000000000D3")!
        let diningItemId = UUID(uuidString: "00000000-0000-0000-0000-0000000000D4")!
        let rentId = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
        let waterId = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
        let sep1 = pacificNoon(2026, 9, 1)
        let sep2 = pacificNoon(2026, 9, 2)

        func receipt(
            id: UUID,
            merchant: String,
            date: Date,
            amountMinor: Int,
            category: ReceiptCategory
        ) -> Receipt {
            Receipt(
                id: id,
                merchantName: merchant,
                date: date,
                currency: .usd,
                payerPersonId: me.id,
                source: .photo,
                rawTotalMinor: amountMinor,
                taxMinor: 0,
                tipMinor: 0,
                discountMinor: 0,
                rawOCRLayout: nil,
                createdAt: date,
                updatedAt: date,
                category: category
            )
        }

        func template(
            id: UUID,
            name: String,
            amountMinor: Int?,
            anchorDay: Int,
            lastGenerated: Date
        ) -> RecurringBill {
            RecurringBill(
                id: id,
                displayName: name,
                currency: .usd,
                payerPersonId: me.id,
                category: .home,
                amountMinor: amountMinor,
                schedule: .monthly(every: 1, anchorDay: anchorDay),
                startDate: pacificNoon(2026, 1, anchorDay),
                endDate: nil,
                isPaused: false,
                lastGeneratedOccurrence: lastGenerated,
                note: nil,
                createdAt: pacificNoon(2026, 1, 1)
            )
        }

        let groceryItem = ReceiptItem(
            id: groceryItemId, receiptId: groceryId, name: "本月采购",
            quantity: 1, amountMinor: 120_000, sourceLineReference: "GROCERIES"
        )
        let diningItem = ReceiptItem(
            id: diningItemId, receiptId: diningId, name: "越南粉",
            quantity: 1, amountMinor: 48_000, sourceLineReference: "PHO"
        )
        let ledger = LedgerViewModel(selfPerson: me, people: [], initialBalances: [:])
        var snapshot = ledger.currentSnapshot
        snapshot.receipts = [
            receipt(id: groceryId, merchant: "99 Ranch Market #208", date: sep2, amountMinor: 120_000, category: .groceries),
            receipt(id: diningId, merchant: "Pho 99", date: sep1, amountMinor: 48_000, category: .dining),
        ]
        snapshot.receiptItems = [groceryItem, diningItem]
        snapshot.itemShares = [
            ItemShare(id: UUID(), receiptItemId: groceryItemId, personId: me.id, amountMinor: 120_000, isManualOverride: false),
            ItemShare(id: UUID(), receiptItemId: diningItemId, personId: me.id, amountMinor: 48_000, isManualOverride: false),
        ]
        snapshot.recurringBills = [
            template(id: rentId, name: "房租", amountMinor: 185_000, anchorDay: 15, lastGenerated: pacificNoon(2026, 8, 15)),
            template(id: waterId, name: "水电", amountMinor: nil, anchorDay: 1, lastGenerated: sep1),
        ]
        snapshot.pendingRecurringAmountEntries = [
            PendingRecurringAmountEntry(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!,
                billId: waterId,
                occurrence: sep1
            )
        ]
        ledger.replaceLedger(with: snapshot)
        return ledger
    }

    private static func snapshotSettings(usdBudgetMinor: Int) -> SettingsViewModel {
        SettingsViewModel(settingsStore: SnapshotSettingsStore(budgets: [.usd: usdBudgetMinor]))
    }
}

/// 快照专用。不能走 `UserDefaults`，否则会把预算写进这台机器的真实设置。
private final class SnapshotSettingsStore: AppSettingsStoring {
    private var budgets: [Currency: Int]

    init(budgets: [Currency: Int]) {
        self.budgets = budgets
    }

    func loadDefaultCurrency() -> Currency { .usd }
    func saveDefaultCurrency(_ currency: Currency) {}
    func loadDefaultPayerId() -> UUID? { nil }
    func saveDefaultPayerId(_ personId: UUID?) {}

    func loadMonthlyBudgetMinor(for currency: Currency) -> Int? {
        budgets[currency]
    }

    func saveMonthlyBudgetMinor(_ minorUnits: Int?, for currency: Currency) {
        if let minorUnits, minorUnits > 0 {
            budgets[currency] = minorUnits
        } else {
            budgets[currency] = nil
        }
    }
}

extension UISnapshotHarnessTests {
    func testReviewMerchantFitsAtAX5() throws {
        for (page, name) in [("review", "HAWAII SUPERMARKET"), ("review-unassigned", "COSTCO WHOLESALE")] {
            let screen = try XCTUnwrap(Self.screens().first { $0.name == page })
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            defer { window.isHidden = true }
            window.frame = CGRect(x: 0, y: 0, width: Self.iPhone15.width, height: screen.height ?? Self.iPhone15.height)
            window.overrideUserInterfaceStyle = .light
            let host = UIHostingController(rootView: screen.content.appRootEnvironment())
            window.rootViewController = host
            window.isHidden = false
            host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            host.view.frame = window.bounds
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            host.view.layoutIfNeeded()

            // An accessibility value still contains the complete string when the field draws an ellipsis.
            var pending = [host.view!]
            var found = false
            while let view = pending.popLast() {
                guard !view.isHidden, view.alpha > 0 else { continue }
                pending.append(contentsOf: view.subviews)
                if let field = view as? UITextField, field.text == name {
                    found = true
                    let font = try XCTUnwrap(field.font)
                    let rect = field.textRect(forBounds: field.bounds)
                    let visible = field.convert(rect.intersection(field.bounds), to: window).intersection(window.bounds)
                    XCTAssertFalse(visible.isEmpty, page)
                    let width = (name as NSString).size(withAttributes: [.font: font]).width
                    XCTAssertLessThanOrEqual(width, visible.width + 0.5, "\(page) AX5: \(name)")
                } else if let editor = view as? UITextView, editor.text == name {
                    found = true
                    let visible = editor.convert(editor.bounds, to: window).intersection(window.bounds)
                    XCTAssertFalse(visible.isEmpty, page)
                    let needed = editor.sizeThatFits(CGSize(width: visible.width, height: .greatestFiniteMagnitude))
                    XCTAssertLessThanOrEqual(needed.height, visible.height + 1, "\(page) AX5: \(name)")
                }
            }
            XCTAssertTrue(found, "\(page): no visible merchant input for \(name)")
        }
    }

    func testHistoryAmountStaysTogetherOnSE() throws {
        let screen = try XCTUnwrap(Self.screens().first { $0.name == "history-amount" })
        let shot = Self.snapshot(screen.content, size: Self.iPhoneSE, style: .dark, contentSize: .large)
        let image = try XCTUnwrap(shot.image)
        let page = try XCTUnwrap(image.cgImage)
        let pixels = try grayPixels(page)

        // Render fresh one-line samples at the title's type size. Smaller amounts in detail rows don't count.
        // Locate the unchanged amount first so a similar-looking 5 cannot stand in for the 8.
        var previous = CGRect.null
        for amount in ["$15.00", "$18.00"] {
            let renderer = ImageRenderer(content: Text(verbatim: amount).font(.title2.bold()).dynamicTypeSize(.large)
                .fixedSize().foregroundStyle(.white).background(Color.black))
            renderer.scale = image.scale
            let sample = try XCTUnwrap(renderer.cgImage)
            let match = try locateTitleAmount(sample, in: pixels, width: page.width, height: page.height, excluding: previous)
            previous = try XCTUnwrap(match, "history-amount SE: missing single-line \(amount) in title")
        }
    }

    private func grayPixels(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height)
        try bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    private func locateTitleAmount(_ sample: CGImage, in pixels: [UInt8], width: Int, height: Int,
                                   excluding: CGRect) throws -> CGRect? {
        let reference = try grayPixels(sample)
        guard sample.width <= width, sample.height <= height else { return nil }
        // Ignore antialiased edges and compare only high-confidence ink and background.
        var ink = [Int](), paper = [Int]()
        for y in stride(from: 0, to: sample.height, by: 2) {
            for x in stride(from: 0, to: sample.width, by: 2) {
                let brightness = reference[y * sample.width + x]
                if brightness > 230 { ink.append(y * width + x) }
                if brightness < 25 { paper.append(y * width + x) }
            }
        }
        guard !ink.isEmpty, !paper.isEmpty else { return nil }
        let anchor = ink[ink.count / 2]
        var best = ink.count / 8
        var result: CGRect?
        for y in 0...(height - sample.height) {
            search: for x in 0...(width - sample.width) {
                let base = y * width + x
                guard pixels[base + anchor] > 100 else { continue }
                var misses = 0
                for offset in ink where pixels[base + offset] < 100 {
                    misses += 1
                    if misses >= best { continue search }
                }
                for offset in paper where pixels[base + offset] > 165 {
                    misses += 1
                    if misses >= best { continue search }
                }
                let box = CGRect(x: x, y: y, width: sample.width, height: sample.height)
                guard !box.intersects(excluding) else { continue }
                best = misses
                result = box
                if best == 0 { return result }
            }
        }
        return result
    }
}
