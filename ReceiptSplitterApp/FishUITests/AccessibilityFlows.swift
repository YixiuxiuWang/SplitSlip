import SwiftUI
import XCTest

@MainActor
extension FishUITests {
    private func axButton(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func axInspect(_ app: XCUIApplication, _ page: String,
                           requiring labels: [String], together: Bool = false) throws {
        let root = try app.snapshot()
        var buttons: [any XCUIElementSnapshot] = []
        func visit(_ node: any XCUIElementSnapshot, in viewport: CGRect) {
            // OceanTabBar is custom. UIKit navigation, keyboard and menu picker chrome are not.
            switch node.elementType {
            case .navigationBar, .toolbar, .statusBar, .keyboard, .tabBar: return
            case .button, .menuButton:
                if viewport.intersects(node.frame) {
                    buttons.append(node)
                }
            default: break
            }
            let clip = node.elementType == .scrollView ? viewport.intersection(node.frame) : viewport
            for child in node.children { visit(child, in: clip) }
        }
        visit(root, in: root.frame)

        // Collect every offender before restoring launch()'s fail-fast behavior for navigation.
        let previous = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previous }
        print("NIGHT_AX \(page) buttons=\(buttons.count)")
        for (index, button) in buttons.enumerated() {
            let label = button.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let frame = button.frame
            let name = label.isEmpty ? "#\(index) id=\(button.identifier)" : label
            let readable = label.rangeOfCharacter(from: .alphanumerics) != nil
            // AX frames are in points. Subtract only floating point rounding noise.
            // UIKit exposes the same Menu again as a nameless pop-up button.
            // Count it once, only when the labeled control owns exactly that frame.
            if label.isEmpty && buttons.contains(where: { candidate in
                abs(candidate.frame.minX - frame.minX) < 1e-6 && abs(candidate.frame.maxX - frame.maxX) < 1e-6 &&
                    abs(candidate.frame.minY - frame.minY) < 1e-6 && abs(candidate.frame.maxY - frame.maxY) < 1e-6 &&
                    ["货币", "更多账本操作", "默认付款人"].contains(where: { candidate.label.hasPrefix($0) })
            }) {
                print("NIGHT_AX \(page) shared menu frame \(frame)")
                continue
            }
            if !readable || frame.width < 44 - 1e-6 || frame.height < 44 - 1e-6 {
                let detail = "NIGHT_AX \(page) \(name) \(frame.width)x\(frame.height) readable=\(readable)"
                print(detail)
                if !readable {
                    print("NIGHT_AX ancestors \(buttons.filter { $0.frame.intersects(frame) }.map { "\($0.label) \($0.frame)" })")
                }
                XCTFail(detail)
            }
        }
        for group in (together ? [labels] : labels.map { [$0] }) {
            if buttons.contains(where: { button in group.allSatisfy { button.label.contains($0) } }) { continue }
            let detail = "NIGHT_AX \(page) missing \(group), visible: \(buttons.map { "\($0.label) \($0.frame.size)" })"
            print(detail)
            XCTFail(detail)
        }
        let large = mode == "ax"
        // Compare the AX frame to a complete, unconstrained line at the same
        // size. iOS can flag a fractionally rounded CJK line as clipped.
        let styles: [String: Font] = [
            "净额 · 我欠别人": .subheadline.weight(.medium),
            "未结账款": .body.weight(.semibold),
            "最近账单": .body.weight(.semibold),
            "结算总览": .subheadline.weight(.semibold),
            "全部 106": .subheadline.weight(.semibold),
            "我欠对方": .footnote, "对方欠我": .footnote
        ]
        var reference: [String: CGSize] = [:]
        if page == "ledger" || page == "balance" || page.hasPrefix("receipt") {
            for (title, font) in styles {
                let line = Text(verbatim: title).font(font).fixedSize()
                    .environment(\.dynamicTypeSize, large ? .accessibility5 : .large)
                reference[title] = UIHostingController(rootView: line)
                    .sizeThatFits(in: CGSize(width: 1600, height: 1000))
            }
        }
        let fullLines = reference
        let pixel: CGFloat = mode == "se" ? 0.5 : 1.0 / 3.0
        try app.performAccessibilityAudit(for: [.textClipped, .dynamicType, .sufficientElementDescription]) { issue in
            if let element = issue.element {
                print("NIGHT_AX \(page) \(element.label) \(element.frame) \(issue.compactDescription)")
            } else {
                print("NIGHT_AX \(page) \(issue.detailedDescription)")
            }
            if issue.auditType == .textClipped, let element = issue.element,
               let size = fullLines[element.label] {
                let bounds = element.frame
                print("NIGHT_LINE \(element.label) ideal \(size) actual \(bounds.size)")
                return size.width > 0 && size.height > 0 &&
                    bounds.width + pixel + 1e-6 >= size.width &&
                    bounds.height + pixel + 1e-6 >= size.height
            }
            // Dynamic Type also inspects the rendered labels inside combined elements.
            // Initials are decorative. Keep diagnostics for the system's partial-support
            // warnings and check the actual tab, number and row layout at AX5 below.
            guard issue.auditType == .dynamicType, let element = issue.element else { return false }
            let frame = element.frame
            // The 42 pt decorative avatar can land one physical pixel short.
            if abs(frame.width - 42) <= 0.5, abs(frame.height - 42) <= 0.5,
               element.label.count == 1, element.label.first?.isLetter == true { return true }
            guard issue.compactDescription.contains("partially unsupported") else { return false }
            // Require a measured line, including inside a combined button. The
            // smallest regular line is caption2. AX5 must more than double it.
            // Concrete tab, money and receipt measurements are asserted below.
            guard !element.label.isEmpty, frame.width > 0 else { return false }
            return frame.height >= (large ? 30 : 13)
        }
    }

    func testAXMainPages() throws {
        let app = launch("ledger")
        reveal(axButton(app, "拍照识别"), in: app)
        try axInspect(app, "record", requiring: ["拍照识别", "录入", "账本", "统计", "设置"])
        reveal(axButton(app, "手动录入"), in: app)
        try axInspect(app, "entry", requiring: ["手动录入"])
        let record = app.buttons["录入"]
        let stats = app.buttons["统计"]
        XCTAssertFalse(record.frame.intersects(stats.frame))
        print("NIGHT_SIZE tabs \(record.frame)")
        if mode == "ax" { XCTAssertGreaterThan(record.frame.height, 64) }
        capture(app, "AXRecord")

        tap(app.buttons["统计"], in: app)
        reveal(axButton(app, "货币"), in: app)
        XCTAssertTrue(app.buttons["统计"].isSelected)
        try axInspect(app, "stats", requiring: ["货币", "花费", "冰箱", "月", "周"])
        capture(app, "AXStats")
        let menu = axButton(app, "货币")
        reveal(menu, in: app)
        XCTAssertTrue([menu.label, menu.value as? String ?? ""].joined().contains("USD"))
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        tap(app.buttons["RMB"], in: app)
        XCTAssertTrue([menu.label, menu.value as? String ?? ""].joined().contains("RMB"))

        tap(app.buttons["设置"], in: app)
        reveal(axButton(app, "跟鱼同步"), in: app)
        XCTAssertTrue(app.buttons["设置"].isSelected)
        try axInspect(app, "settings", requiring: ["跟鱼同步"])
        reveal(axButton(app, "覆盖导入"), in: app)
        try axInspect(app, "backup", requiring: ["覆盖导入"])
        capture(app, "AXSettings")
    }

    func testAXLedgerRows() throws {
        let app = launch("ledger")
        tap(app.buttons["账本"], in: app)
        reveal(app.buttons["添加成员"], in: app)
        try axInspect(app, "ledger", requiring: ["添加成员"])
        let net = app.staticTexts["净额"]
        XCTAssertTrue((net.value as? String)?.hasPrefix("-$") == true)
        print("NIGHT_SIZE net \(net.frame)")
        XCTAssertTrue(app.frame.contains(net.frame))
        XCTAssertGreaterThan(net.frame.height, mode == "ax" ? 60 : 44)
        capture(app, "AXLedger")
        let rows = [
            ("OCEAN MART", "$42.75"),
            ("NORTH PACIFIC INTERNATIONAL WHOLESALE MARKET AND GARDEN CENTER", "$1234567.89"),
            ("未命名商家", "$5.26")
        ]
        for (index, row) in rows.enumerated() {
            let predicate = NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", row.0, row.1)
            let button = app.buttons.matching(predicate).firstMatch
            reveal(button, in: app)
            print("NIGHT_SIZE row\(index) \(button.frame)")
            if mode == "ax" { XCTAssertGreaterThan(button.frame.height, 80) }
            if index > 0 { capture(app, "AXReceipt\(index)") }
            try axInspect(app, "receipt\(index)", requiring: [row.0, row.1], together: true)
        }
    }

    func testAXMemberColors() throws {
        let app = launch("ledger")
        tap(app.buttons["账本"], in: app)
        tap(app.buttons["添加成员"], in: app)
        let colors = ["青蓝色", "蓝色", "玫红色", "紫色", "紫红色", "蓝灰色"]
        let options = colors.map { app.buttons["主题色，\($0)"] }
        for option in options {
            reveal(option, in: app)
            XCTAssertGreaterThanOrEqual(min(option.frame.width, option.frame.height), 44 - 1e-6)
        }
        XCTAssertTrue(options[1].isSelected)
        tap(options[5], in: app)
        XCTAssertTrue(options[5].isSelected)
        XCTAssertFalse(options[1].isSelected)
        capture(app, "AXMember")
    }

    func testAXSettlementAmounts() throws {
        let app = launch("ledger")
        tap(app.buttons["账本"], in: app)
        let ak = NSPredicate(format: "label CONTAINS 'AK' AND label CONTAINS '对方欠我' AND label CONTAINS '+$12.75'")
        let person = app.buttons.matching(ak).firstMatch
        reveal(person, in: app)
        try axInspect(app, "balance", requiring: ["AK", "对方欠我", "+$12.75"], together: true)
        tap(person, in: app)
        reveal(app.staticTexts["AK"], in: app)
        tap(app.navigationBars.buttons["结清"], in: app)
        reveal(app.staticTexts["待结清 $12.75"], in: app)
        for (chip, amount, action) in [("一半", "6.37", "部分结清"), ("全额", "12.75", "全额结清")] {
            let option = app.buttons[chip]
            reveal(option, in: app)
            // The edge must respond too. The old label only captured the text.
            option.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09)).tap()
            let field = app.textFields.matching(NSPredicate(format: "value == %@", amount)).firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 4), "NIGHT_AX \(chip) expected \(amount)")
            let save = app.buttons[action]
            reveal(save, in: app)
            XCTAssertTrue(save.isEnabled && save.isHittable, "NIGHT_AX \(action) \(save.frame.size)")
            try axInspect(app, action, requiring: [chip, action])
            capture(app, chip == "一半" ? "AXHalf" : "AXFull")
        }
    }
}
