import XCTest

@MainActor
extension FishUITests {
    private func ledgerSettings() -> XCUIApplication {
        let app = launch("ledger")
        tap(app.buttons["设置"], in: app)
        reveal(app.staticTexts["账本数据"], in: app)
        return app
    }

    // The menu changes the default payer. The ledger's self person stays fixed.
    func testSettingsDefaultPayerRoundTrip() {
        let app = ledgerSettings()
        let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS '默认付款人'")).firstMatch
        reveal(picker, in: app)

        func expectPayer(_ name: String) {
            let selected = NSPredicate(
                format: "exists == true AND hittable == true AND (value == %@ OR label ENDSWITH %@)",
                name, name
            )
            wait(for: [XCTNSPredicateExpectation(predicate: selected, object: picker)], timeout: 3)
        }

        func choosePayer(_ name: String) {
            reveal(picker, in: app)
            XCTAssertGreaterThanOrEqual(picker.frame.height, 44 - 1e-6)
            picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.07)).tap()
            let option = NSPredicate(
                format: "label == %@ AND (elementType == %lu OR elementType == %lu)",
                name, XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.menuItem.rawValue
            )
            tap(app.descendants(matching: .any).matching(option).firstMatch, in: app)
            expectPayer(name)
        }

        expectPayer("我")
        choosePayer("AK")
        capture(app, "settings-payer-ak")
        choosePayer("我")
        capture(app, "settings-payer-self")
    }

    func testSettingsExportBackupAndCancel() {
        let app = ledgerSettings()
        let export = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '导出账本'")).firstMatch
        tap(export, in: app)

        // UIActivityViewController can hide the .json extension in its file preview.
        let preview = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '记账备份-'")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 3), "Missing generated backup in the share sheet")
        let close = app.buttons.matching(NSPredicate(
            format: "label IN %@ OR identifier == 'Close'", ["关闭", "取消", "Close", "Cancel"] as NSArray
        )).firstMatch
        reveal(close, in: app)
        capture(app, "settings-export-preview")
        tap(close, in: app)

        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: preview)
        let returned = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true"), object: export
        )
        wait(for: [dismissed, returned], timeout: 3)
        capture(app, "settings-export-cancelled")
    }

    func testSettingsUnpairedSyncStatus() {
        let app = ledgerSettings()
        let sync = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '跟鱼同步'")).firstMatch
        tap(sync, in: app)
        reveal(app.staticTexts["还没配对"], in: app)
        capture(app, "settings-sync-unpaired")

        let hint = app.staticTexts["在微信里对鱼说「配对手机」，再把这里的数字发给她"]
        reveal(hint, in: app)
        XCTAssertFalse(app.buttons["以手机这本为准，重新发"].exists)
        XCTAssertEqual(app.switches.count, 0, "The unpaired screen should only offer pairing instructions")
        capture(app, "settings-sync-instructions")
    }
}
