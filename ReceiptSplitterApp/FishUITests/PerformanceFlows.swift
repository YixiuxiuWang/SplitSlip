import XCTest

@MainActor
extension FishUITests {
    func testLargeLedgerTimings() {
        let app = launch("large")
        let ledger = app.buttons["账本"]
        let all = perfCount(2000, in: app)
        let updated = perfCount(2001, in: app)
        let nav = app.navigationBars["所有账单"]
        let ocean = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "OCEAN MART", "$42.75"
        )).firstMatch
        let other = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "NORTH PACIFIC")).firstMatch
        let search = app.searchFields.firstMatch
        let visible = "exists == true AND hittable == true"
        let clock = ProcessInfo.processInfo

        // Reuse launch arguments, but time a new process including fixture creation.
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        var start = clock.systemUptime
        app.launch()
        perfWait(ledger, visible + " AND enabled == true")
        perfLog("restart", start, "ready=\(ledger.label)")

        start = clock.systemUptime
        ledger.tap()
        perfWait(ledger, "exists == true AND selected == true")
        perfWait(all)
        perfLog("ledger", start, all.label)
        reveal(all, in: app)
        start = clock.systemUptime
        all.tap()
        perfWait(nav)
        perfWait(ocean, visible)
        perfLog("open_2000", start, "\(nav.label) \(ocean.label)")
        XCTAssertTrue(other.exists)

        let initialY = ocean.frame.minY
        start = clock.systemUptime
        app.swipeUp()
        perfWait(ocean, "exists == false OR hittable == false")
        perfLog("scroll", start, "first_hittable=\(ocean.exists && ocean.isHittable)")
        if ocean.exists { XCTAssertLessThan(ocean.frame.minY, initialY) }
        XCTAssertTrue(nav.exists)
        app.swipeDown(velocity: .fast)
        perfWait(ocean, visible)
        tap(search, in: app)
        // Uppercase input and Return commit the query before checking the filter.
        let query = "OCEAN MART"
        start = clock.systemUptime
        search.typeText(query + "\n")
        perfWait(search, "exists == true AND value == 'OCEAN MART'")
        perfWait(other, "exists == false")
        perfWait(ocean, visible)
        perfLog("search", start, "\(search.value as? String ?? "") -> \(ocean.label)")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "$")).count, 1)
        capture(app, "perf-search")
        let dismiss = app.buttons.matching(NSPredicate(
            format: "label IN %@", ["取消", "关闭", "Close", "Cancel"] as NSArray
        )).firstMatch
        tap(dismiss, in: app)
        perfWait(other)
        tap(nav.buttons.firstMatch, in: app)
        perfWait(all)
        XCTAssertFalse(nav.exists)

        tap(app.buttons["统计"], in: app)
        func metric(_ label: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label == %@ AND value CONTAINS '$'", label)).firstMatch
        }
        perfWait(metric("本周花费"))
        let month = app.buttons["月"]
        let monthly = metric("本月花费")
        reveal(month, in: app)
        start = clock.systemUptime
        month.tap()
        perfWait(monthly)
        perfLog("month", start, "\(monthly.label) \(monthly.value as? String ?? "")")
        XCTAssertTrue(month.isSelected)
        XCTAssertFalse(app.staticTexts["本周花费"].exists)
        let four = app.buttons["4"]
        let shorter = app.staticTexts["最近 4 个月"]
        reveal(four, in: app)
        XCTAssertTrue(app.staticTexts["最近 8 个月"].exists)
        start = clock.systemUptime
        four.tap()
        perfWait(shorter)
        perfLog("months_8_to_4", start, shorter.label)
        XCTAssertEqual(four.value as? String, "已选择")

        tap(app.buttons["录入"], in: app)
        tap(app.buttons["手动录入"], in: app)
        for (label, input) in [("商家", "K9"), ("总额", "19"), ("项目名", "307"), ("金额", "19")] {
            let field = tap(app.textFields[label], in: app)
            field.typeText(input)
            perfWait(field, "exists == true AND value == '\(input)'")
        }
        tap(app.buttons["添加项目"], in: app)
        perfWait(app.staticTexts["307"])
        XCTAssertTrue(app.staticTexts["$19.00"].exists)
        tap(app.buttons["校对"], in: app)
        perfWait(app.navigationBars["校对小票"])
        XCTAssertEqual(app.descendants(matching: .any)["review.merchant"].value as? String, "K9")
        tap(app.buttons["继续分账"], in: app)
        perfWait(app.buttons["我已选择参与分账"])
        tap(app.buttons["继续分账（1人）"], in: app)
        perfWait(app.buttons["切换我所有项目"], "exists == true AND value == '$19.00'")
        let save = app.buttons["保存入账"]
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled)
        start = clock.systemUptime
        save.tap()
        perfWait(ledger, "exists == true AND selected == true")
        perfWait(updated)
        perfLog("save", start, updated.label)
        XCTAssertFalse(all.exists)
        reveal(updated, in: app)
        capture(app, "perf-saved")
    }

    private func perfCount(_ count: Int, in app: XCUIApplication) -> XCUIElement {
        let digits = String(count)
        let pattern = ".*全部\\s*\(digits.prefix(1)),?\(digits.dropFirst())\\D*"
        return app.buttons.matching(NSPredicate(format: "label MATCHES %@", pattern)).firstMatch
    }

    private func perfWait(
        _ element: XCUIElement, _ condition: String = "exists == true",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let predicate = NSPredicate(format: condition)
        if predicate.evaluate(with: element) { return }
        let change = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 5), .completed,
                       "Expected \(condition) on \(element)", file: file, line: line)
    }

    // Includes XCUITest event dispatch, idle synchronization and result queries.
    // Read diagnostic labels and capture screenshots outside the measured interval.
    private func perfLog(_ stage: String, _ start: TimeInterval, _ result: @autoclosure () -> String) {
        let seconds = ProcessInfo.processInfo.systemUptime - start
        print("NIGHT_PERF stage=\(stage) seconds=\(seconds) result=\(result())")
    }
}
