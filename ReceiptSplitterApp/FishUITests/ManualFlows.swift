import XCTest

@MainActor
extension FishUITests {
    func testManualUnequalSplitEditAndDelete() {
        let app = launch("ledger")
        tap(app.buttons["手动录入"], in: app)

        // A short uppercase shop code plus a digit avoids a Pinyin word.
        enterManual("K7", in: "商家", app: app)
        enterManual("32", in: "总额", app: app)
        addManualItem("101", amount: "24", in: app)
        addManualItem("202", amount: "8", in: app)
        tap(app.buttons["校对"], in: app)

        XCTAssertTrue(app.navigationBars["校对小票"].waitForExistence(timeout: 3))
        expectManualValue("K7", on: app.descendants(matching: .any)["review.merchant"])
        func checkTargets(_ names: [String]) {
            for name in names {
                let button = app.buttons[name]
                XCTAssertTrue(button.exists, name)
                let rect = button.frame
                XCTAssertGreaterThanOrEqual(min(rect.width, rect.height), 44 - 1e-6, "\(name) \(rect)")
            }
        }
        checkTargets(["添加项目", "删除第 1 项，101", "删除第 2 项，202", "继续分账"])
        tap(app.buttons["继续分账"], in: app)
        XCTAssertTrue(app.buttons["我已选择参与分账"].waitForExistence(timeout: 3))
        checkTargets(["全选", "添加成员", "AK未参与分账", "我已选择参与分账"])
        tap(app.buttons["AK未参与分账"], in: app)
        XCTAssertTrue(app.buttons["AK已选择参与分账"].waitForExistence(timeout: 3))
        tap(app.buttons["继续分账（2人）"], in: app)

        // The two items start evenly split. Only the first is shared.
        let second = app.descendants(matching: .any).matching(identifier: "AK，202").firstMatch
        reveal(second, in: app)
        expectManualValue("已选择，$4.00", on: second)
        checkTargets(["切换AK所有项目", "AK，202", "保存入账"])
        XCTAssertTrue(app.buttons["切换AK所有项目"].isSelected)
        let saveButton = app.buttons["保存入账"]
        XCTAssertLessThan(second.frame.midY, saveButton.frame.minY - 12)
        capture(app, "manual-split-target")
        tap(second, in: app)
        expectManualValue("未选择", on: second)
        XCTAssertFalse(app.buttons["切换AK所有项目"].isSelected)
        checkManualTotals(in: app)
        reveal(app.staticTexts["AK 欠我 $12.00"], in: app)
        capture(app, "manual-unequal")
        tap(app.buttons["保存入账"], in: app)

        let all = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "全部 107")).firstMatch
        reveal(manualBalance("+$24.75", in: app), in: app)
        reveal(all, in: app)
        let receipt = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "K7", "$32.00"
        )).firstMatch
        tap(receipt, in: app)
        checkManualDetail("K7", in: app)
        reveal(app.staticTexts["AK $12.00 · 我 $12.00"], in: app)
        capture(app, "manual-detail")

        tap(app.buttons["编辑账单内容"], in: app)
        XCTAssertTrue(app.staticTexts["编辑账单"].waitForExistence(timeout: 3))
        let shop = app.descendants(matching: .any)["review.merchant"]
        expectManualValue("K7", on: shop)
        tap(shop, in: app)
        shop.typeKey("a", modifierFlags: .command)
        shop.typeText("K72")
        expectManualValue("K72", on: shop)
        tap(app.buttons["继续分账"], in: app)
        checkManualTotals(in: app)
        tap(app.buttons["保存修改"], in: app)
        checkManualDetail("K72", in: app)

        tap(app.navigationBars.buttons["删除账单"], in: app)
        let prompt = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "删除这张账单？"))
        XCTAssertTrue(prompt.firstMatch.waitForExistence(timeout: 3))
        let dialog = app.alerts.firstMatch.exists ? app.alerts.firstMatch : app.sheets.firstMatch
        tap(dialog.buttons["删除账单"], in: app)

        // Both the count and AK's original receivable must be restored.
        let restored = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "全部 106")).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 3))
        XCTAssertFalse(all.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "K7")).firstMatch.exists)
        XCTAssertTrue(manualBalance("+$12.75", in: app).waitForExistence(timeout: 3))
        let original = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "OCEAN MART", "$42.75"
        )).firstMatch
        reveal(original, in: app)
        capture(app, "manual-restored")
    }

    func testElevenMemberGridTargets() throws {
        let app = launch("ledger")
        tap(app.buttons["手动录入"], in: app)
        enterManual("K7", in: "商家", app: app)
        enterManual("22", in: "总额", app: app)
        addManualItem("101", amount: "11", in: app)
        addManualItem("202", amount: "11", in: app)
        tap(app.buttons["校对"], in: app)
        tap(app.buttons["继续分账"], in: app)
        tap(app.buttons["全选"], in: app)
        tap(app.buttons["继续分账（11人）"], in: app)

        let names = ["我", "AK", "BL", "CM", "DN", "EJ", "FS", "GRT", "HW", "JAX", "KR"]
        let cells = app.descendants(matching: .any)
        func check(excluding name: String? = nil) throws {
            var found = [String: String]()
            func visit(_ node: any XCUIElementSnapshot) {
                if node.label.hasSuffix("，101") || node.label.hasSuffix("，202") {
                    XCTAssertNil(found[node.label], "Duplicate target \(node.label)")
                    found[node.label] = node.value as? String
                    XCTAssertGreaterThanOrEqual(min(node.frame.width, node.frame.height), 44 - 1e-6)
                }
                for child in node.children { visit(child) }
            }
            visit(try app.snapshot())
            for person in names {
                let included = name == nil ? "已选择，$1.00" : "已选择，$1.10"
                XCTAssertEqual(found["\(person)，101"], person == name ? "未选择" : included, person)
                XCTAssertEqual(found["\(person)，202"], "已选择，$1.00", person)
            }
        }
        let first = cells["我，101"]
        let last = cells["KR，101"]
        reveal(first, in: app)
        let header = app.buttons["切换KR所有项目"]
        let footer = app.buttons["保存入账"]
        let visibleCenter = (header.frame.maxY + footer.frame.minY) / 2
        let grid = first.frame.union(last.frame)
        if grid.maxY > footer.frame.minY || grid.minY < header.frame.maxY {
            let distance = grid.midY - visibleCenter
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.51, dy: 0.56))
            let end = start.withOffset(CGVector(dx: 0, dy: -distance))
            start.press(forDuration: 0.03, thenDragTo: end,
                        withVelocity: XCUIGestureVelocity(rawValue: 110), thenHoldForDuration: 0.25)
        }
        try check()
        XCTAssertLessThan(first.frame.midY, last.frame.midY)
        XCTAssertGreaterThanOrEqual(first.frame.minY, app.buttons["切换KR所有项目"].frame.maxY)
        XCTAssertLessThanOrEqual(last.frame.maxY, app.buttons["保存入账"].frame.minY)
        capture(app, "split-eleven-before")
        for name in names {
            let cell = cells["\(name)，101"]
            tap(cell, in: app)
            try check(excluding: name)
            tap(cell, in: app)
            try check()
        }
        let right = names.map { cells["\($0)，101"].frame.maxX }.max() ?? 0
        if right - last.frame.maxX >= 44 - 1e-6 {
            let empty = last.coordinate(withNormalizedOffset: CGVector(dx: 1.5, dy: 0.5))
            empty.tap()
            try check()
            empty.press(forDuration: 0.55, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            try check()
        }
        capture(app, "split-eleven-restored")
    }

    private func addManualItem(_ code: String, amount: String, in app: XCUIApplication) {
        // The previous add can leave the name above the small-screen viewport.
        let name = app.textFields["项目名"]
        if app.staticTexts["已添加"].exists && !name.isHittable {
            app.scrollViews.firstMatch.swipeDown()
        }
        enterManual(code, in: "项目名", app: app)
        enterManual(amount, in: "金额", app: app)
        tap(app.buttons["添加项目"], in: app)
        XCTAssertTrue(app.staticTexts[code].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["$\(amount).00"].waitForExistence(timeout: 3))
    }

    private func enterManual(_ text: String, in label: String, app: XCUIApplication) {
        let field = tap(app.textFields[label], in: app)
        // Keep the keyboard up between fields. Return can race the switch to decimal input.
        if label == "金额" {
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2))
        }
        field.typeText(text)
        expectManualValue(text, on: field)
    }

    private func expectManualValue(
        _ value: String, on element: XCUIElement, file: StaticString = #filePath, line: UInt = #line
    ) {
        let predicate = NSPredicate(format: "exists == true AND value == %@", value)
        let change = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 3), .completed,
                       "Expected \(value) on \(element)", file: file, line: line)
    }

    private func checkManualTotals(in app: XCUIApplication) {
        let ak = app.buttons["切换AK所有项目"]
        reveal(ak, in: app)
        expectManualValue("$12.00", on: ak)
        expectManualValue("$20.00", on: app.buttons["切换我所有项目"])
    }

    private func manualBalance(_ amount: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@ AND label CONTAINS %@", "AK", "对方欠我", amount
        )).firstMatch
    }

    private func checkManualDetail(_ merchant: String, in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts[merchant].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["$32.00"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "我付款"))
            .firstMatch.waitForExistence(timeout: 3))
        for (member, amount) in [("我", "$20.00"), ("AK", "$12.00")] {
            let row = app.descendants(matching: .any).matching(NSPredicate(
                format: "label BEGINSWITH %@ AND label CONTAINS %@", member, amount
            )).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 3), "Missing \(member) share of \(amount)")
        }
        XCTAssertTrue(app.staticTexts["AK $12.00 · 我 $12.00"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["我 $8.00"].waitForExistence(timeout: 3))
    }
}
