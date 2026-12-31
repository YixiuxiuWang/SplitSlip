#if !DEBUG || !targetEnvironment(simulator)
#error("Fish UI tests require the Debug simulator fixture.")
#endif

import UIKit
import XCTest

@MainActor
final class FishUITests: XCTestCase {
    var mode: String {
        ProcessInfo.processInfo.environment["FISH_UI_MODE"] ?? "light"
    }

    func launch(_ fixture: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        guard ["move", "ledger", "large", "empty"].contains(fixture),
              ["light", "dark", "se", "ax"].contains(mode) else {
            XCTFail("Unknown UI fixture or mode")
            return app
        }
        if mode == "se" {
            let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
            XCTAssertTrue(["iPhone12,8", "iPhone14,6"].contains(model), "Select an iPhone SE (2nd or 3rd generation)")
        }

        if mode == "dark" {
            let oldStyle = XCUIDevice.shared.appearance
            addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = oldStyle }
            XCUIDevice.shared.appearance = .dark
            XCTAssertEqual(XCUIDevice.shared.appearance, .dark)
        }
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if mode == "ax" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",
                                    UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue]
        }
        app.launchEnvironment = ["FISH_UI_FIXTURE": fixture, "FISH_UI_MODE": mode]
        app.launch()
        if mode == "se" {
            XCTAssertEqual(app.frame.size, CGSize(width: 375, height: 667))
        }
        return app
    }


    func capture(_ app: XCUIApplication, _ name: String) {
        let evidence = XCTAttachment(screenshot: app.screenshot())
        evidence.name = "\(name)-\(mode)"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    @discardableResult
    func tap(_ element: XCUIElement, in app: XCUIApplication,
             file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        reveal(element, in: app, file: file, line: line)
        XCTAssertTrue(element.isEnabled, "Disabled: \(element)", file: file, line: line)
        element.tap()
        return element
    }

    func reveal(_ element: XCUIElement, in app: XCUIApplication,
                file: StaticString = #filePath, line: UInt = #line) {
        // Scroll only while the viewport advances. Lazy lists may not create the row until then.
        // Partly visible rows are hittable even when their center is under the custom tab bar.
        func reachable() -> Bool {
            guard element.exists, element.isHittable else { return false }
            let frame = element.frame
            if frame.midY < app.frame.height * 0.45, element.label.contains("，") {
                let headers = app.buttons.matching(NSPredicate(
                    format: "label BEGINSWITH '切换' AND label ENDSWITH '所有项目'"))
                if let bottom = headers.allElementsBoundByIndex.last?.frame.maxY,
                   frame.minY < bottom { return false }
            }
            if frame.maxY > app.frame.maxY - 240, element.label.contains("，") {
                let save = app.buttons["保存入账"].firstMatch
                if save.exists, save.isHittable, frame.midY >= save.frame.minY - 12 { return false }
            }
            guard frame.midY > app.frame.maxY - 110 else { return true }
            let tab = app.buttons["录入"].firstMatch
            guard tab.exists, tab.isHittable, frame.midY >= tab.frame.minY else { return true }
            return abs(frame.midY - tab.frame.midY) < 1
        }
        if element.waitForExistence(timeout: 2), reachable() { return }
        var visible = Set<String>()
        let viewport = app.frame.insetBy(dx: 0, dy: 70)
        for _ in 0..<10 {
            guard let snapshot = try? app.snapshot() else { break }
            var texts: [any XCUIElementSnapshot] = []
            func visit(_ node: any XCUIElementSnapshot) {
                if node.elementType == .staticText, viewport.intersects(node.frame) { texts.append(node) }
                for child in node.children { visit(child) }
            }
            visit(snapshot)
            let anchor = texts.map { "\($0.label):\(Int($0.frame.minY))" }.joined(separator: "|")
            guard visible.insert(anchor).inserted else { break }
            let target = element.exists ? element.frame : .null
            let height = app.frame.height
            if !target.isNull, target.height > 0, target.midY > -height, target.midY < height * 1.7,
               app.navigationBars["分账"].exists || app.navigationBars["这一步的改动"].exists {
                // A full flick skips compact viewports between the sticky header
                // and the fixed footer. Stop the drag before lifting the finger.
                let delta = min(0.32, max(-0.32, target.midY / height - 0.46))
                guard abs(delta) > 0.025 else { break }
                let y: CGFloat = delta > 0 ? 0.61 : 0.29
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.51, dy: y))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.51, dy: y - delta))
                start.press(forDuration: 0.03, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.25)
            } else if !target.isNull && target.maxY < viewport.minY {
                app.swipeDown(velocity: .slow)
            } else {
                app.swipeUp(velocity: .slow)
            }
            if reachable() { return }
        }
        capture(app, "not-hittable-\(line)")
        XCTFail("Cannot reach \(element)", file: file, line: line)
    }


    func testRootTabs() throws {
        let app = launch("empty")
        let record = app.buttons["录入"]
        let ledger = app.buttons["账本"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertTrue(record.isSelected)
        XCTAssertTrue(ledger.isHittable)
        ledger.tap()

        XCTAssertTrue(app.staticTexts["净额 · 已结清"].waitForExistence(timeout: 4))
        let title = try XCTUnwrap(app.staticTexts.matching(identifier: "账本").allElementsBoundByIndex.max { $0.frame.height < $1.frame.height })
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(ledger.isSelected)
        XCTAssertFalse(record.isSelected)
        let evidence = XCTAttachment(screenshot: app.screenshot())
        evidence.name = "Ledger \(mode) • title \(title.frame.height) pt"
        evidence.lifetime = .keepAlways
        add(evidence)

        // Check actual rendering. A simulator can silently ignore appearance arguments.
        XCTAssertEqual(try isDarkBackground(record), mode == "dark", "Unexpected tab bar appearance")
        if mode == "ax" {
            XCTAssertGreaterThan(title.frame.height, 50, "Large title did not scale to accessibility size")
        }
        XCTAssertTrue(record.isHittable)
        record.tap()
        XCTAssertTrue(record.isSelected)
        XCTAssertFalse(ledger.isSelected)
        if mode == "dark" {
            for dark in [false, true] {
                XCUIDevice.shared.appearance = dark ? .dark : .light
                XCTAssertEqual(XCUIDevice.shared.appearance, dark ? .dark : .light)
                for name in ["设置", "统计", "账本", "录入"] {
                    let tab = app.buttons[name]
                    tab.tap()
                    XCTAssertTrue(tab.isSelected)
                    XCTAssertEqual(try isDarkBackground(tab), dark, name)
                }
                capture(app, dark ? "record-return-dark" : "record-live-light")
            }
        }
    }

    // OceanTabBar uses AppTheme.surface across the full button, behind a small icon and label.
    private func isDarkBackground(_ button: XCUIElement) throws -> Bool {
        let image = try XCTUnwrap(button.screenshot().image.cgImage)
        let gray = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        gray.interpolationQuality = .high
        gray.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return try XCTUnwrap(gray.data).load(as: UInt8.self) < 128
    }
}
