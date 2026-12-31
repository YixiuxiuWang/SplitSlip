import XCTest

@MainActor
extension FishUITests {
    // Match all parts on the same accessibility element, independent of punctuation and line breaks.
    private func moveRow(_ query: XCUIElementQuery, _ parts: String...) -> XCUIElement {
        let predicates = parts.map { NSPredicate(format: "label CONTAINS %@", $0) }
        return query.matching(NSCompoundPredicate(andPredicateWithSubpredicates: predicates)).firstMatch
    }

    private func akReceivable(in app: XCUIApplication) -> XCUIElement {
        moveRow(app.buttons, "AK", "对方欠我", "+$12.75")
    }

    func testMoveThenUndoMigrationFromHistory() {
        let app = launch("move")
        let content = app.descendants(matching: .any)
        reveal(app.staticTexts["要搬 106 笔"], in: app)
        reveal(moveRow(content, "10 位朋友的余额都和旧 App 一样"), in: app)
        // The compact grid combines name and amount. The stacked layout exposes separate labels.
        reveal(moveRow(content, "AK"), in: app)
        reveal(moveRow(content, "$12.75"), in: app)
        capture(app, "MovePreviewAK")

        tap(app.buttons["搬进来"], in: app)
        reveal(app.staticTexts["搬好了 106 笔"], in: app)
        tap(app.buttons["看账本"], in: app)

        // Show the imported receipt even if the list creates it only after scrolling.
        let history = app.buttons["版本记录"]
        reveal(history, in: app)
        XCTAssertTrue(app.buttons["账本"].isSelected)
        XCTAssertTrue(moveRow(app.buttons, "全部 106").waitForExistence(timeout: 5))
        XCTAssertTrue(akReceivable(in: app).waitForExistence(timeout: 5))
        let receipt = moveRow(app.buttons, "OCEAN MART", "$42.75")
        reveal(receipt, in: app)
        if !history.isHittable { app.swipeDown(velocity: .fast) }

        tap(history, in: app)
        let migration = "从旧 App 搬来 106 笔"
        tap(moveRow(app.buttons, "现在", migration, "搬家和导入"), in: app)
        reveal(app.staticTexts["撤掉这一步会拿走当时新增的 106 笔账。"], in: app)
        tap(moveRow(content, "OCEAN MART"), in: app)
        reveal(moveRow(app.staticTexts, "APPLE ×", "$42.75"), in: app)
        reveal(moveRow(app.staticTexts, "AK $12.75", "$30.00"), in: app)
        capture(app, "MoveHistoryShares")
        let barTop = app.buttons["录入"].frame.minY
        for title in ["撤掉这一步", "整本回到这一刻"] {
            let option = app.buttons[title]
            XCTAssertTrue(option.isHittable, title)
            XCTAssertLessThanOrEqual(option.frame.maxY, barTop, title)
        }

        tap(app.buttons["撤掉这一步"], in: app)
        reveal(app.staticTexts["只撤掉这一步，其他账会保留。"], in: app)
        reveal(app.staticTexts["确认后会拿走 106 笔账。"], in: app)
        tap(app.buttons["确认撤掉这一步"], in: app)
        reveal(moveRow(app.buttons, "现在", "撤掉：\(migration)", "回退"), in: app)

        let bar = app.navigationBars["版本记录"]
        let back = bar.buttons.matching(NSPredicate(format: "label != %@", "筛选记录")).firstMatch
        tap(back, in: app)
        reveal(app.staticTexts["净额 · 已结清"], in: app)
        XCTAssertEqual(app.staticTexts["净额"].value as? String, "$0.00")
        reveal(app.staticTexts["还没有成员"], in: app)
        reveal(app.staticTexts["暂无账单记录"], in: app)
        XCTAssertFalse(akReceivable(in: app).exists)
        XCTAssertFalse(receipt.exists)
        capture(app, "MoveRestoredEmptyLedger")
    }

    func testLedgerSettleAKInFull() {
        let app = launch("ledger")
        tap(app.buttons["账本"], in: app)
        tap(akReceivable(in: app), in: app)

        let content = app.descendants(matching: .any)
        reveal(app.staticTexts["AK"], in: app)
        let outstanding = moveRow(content, "USD", "对方欠我", "+$12.75")
        reveal(outstanding, in: app)
        let details = moveRow(app.buttons, "OCEAN MART", "$12.75")
        reveal(details, in: app)
        XCTAssertEqual(details.value as? String, "已收起")
        tap(details, in: app)
        XCTAssertEqual(details.value as? String, "已展开")
        reveal(app.staticTexts["AK 在这单分得"], in: app)
        reveal(app.staticTexts["APPLE"], in: app)
        reveal(app.staticTexts["$12.75"], in: app)
        capture(app, "SettleAKItemShare")

        let settle = app.navigationBars.buttons["结清"]
        tap(settle, in: app)
        reveal(app.staticTexts["待结清 $12.75"], in: app)
        func hasAmount(_ value: String) -> Bool {
            let field = app.textFields.matching(NSPredicate(format: "value == %@", value)).firstMatch
            return field.waitForExistence(timeout: 5)
        }
        // The sheet defaults to full. Change it first so a broken full-amount button cannot pass.
        tap(app.buttons["一半"], in: app)
        XCTAssertTrue(app.buttons["部分结清"].waitForExistence(timeout: 5))
        XCTAssertTrue(hasAmount("6.37"))
        tap(app.buttons["全额"], in: app)
        let save = app.buttons["全额结清"]
        reveal(save, in: app)
        XCTAssertTrue(hasAmount("12.75"))
        XCTAssertTrue(save.isEnabled)
        capture(app, "SettleAKFullAmount")

        tap(save, in: app)
        let paid = moveRow(content, "USD", "已结清", "$0.00")
        reveal(paid, in: app)
        XCTAssertFalse(outstanding.exists)
        XCTAssertTrue(settle.exists)
        XCTAssertFalse(settle.isEnabled)
        XCTAssertTrue(details.exists)
        reveal(moveRow(app.staticTexts, "AK 支付 ·"), in: app)
        reveal(app.staticTexts["-$12.75"], in: app)
        capture(app, "SettleAKPayment")
    }
}
