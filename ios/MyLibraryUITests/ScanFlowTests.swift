import XCTest

final class ScanFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["设置"].tap()
        app.buttons["账号"].tap()
        try XCTSkipUnless(app.buttons["登录"].waitForExistence(timeout: 3), "扫码 UI 测试只在游客书库运行。")
        app.tabBars.buttons["书库"].tap()
        app.buttons["扫码录书"].firstMatch.tap()
        XCTAssertTrue(app.buttons["手动输入"].waitForExistence(timeout: 5))
    }

    private func inputISBN(_ isbn: String) {
        app.buttons["手动输入"].tap()
        let alert = app.alerts["输入 ISBN"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText(isbn)
        alert.buttons["录入"].tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSingleScanLoadingManualSaveAndUndo() {
        inputISBN("9780000000002")
        XCTAssertTrue(app.navigationBars["确认录入"].waitForExistence(timeout: 5))
        if app.buttons["手动填写"].exists {
            XCTAssertFalse(app.buttons["scan.confirmSave"].isEnabled)
            capture("单次扫码-资料查询中")
            app.buttons["手动填写"].tap()
        } else {
            let loadedTitle = app.textFields.matching(NSPredicate(format: "label CONTAINS %@", "书名")).firstMatch
            XCTAssertTrue(app.staticTexts["图书资料查询失败，ISBN 已识别"].exists
                || app.staticTexts["暂未找到图书资料"].exists
                || ((loadedTitle.value as? String).map { !$0.isEmpty && $0 != "未填写" } ?? false))
            capture("单次扫码-查询结果可编辑")
        }
        let title = app.textFields.matching(NSPredicate(format: "label CONTAINS %@", "书名")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        if let previous = title.value as? String, previous != "未填写" {
            title.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
        }
        title.typeText("扫码体验验证")
        app.buttons["scan.confirmSave"].tap()
        XCTAssertTrue(app.otherElements["scan.latestResult"].waitForExistence(timeout: 5))
        capture("单次扫码-保存成功")
        app.buttons["scan.history"].tap()
        XCTAssertTrue(app.navigationBars["本次录入记录"].waitForExistence(timeout: 3))
        let undo = app.buttons.matching(identifier: "撤销").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(undo)
        undo?.tap()
        XCTAssertTrue(app.staticTexts["已撤销"].waitForExistence(timeout: 3))
        capture("录入记录-撤销成功")
        app.buttons["完成"].tap()
        app.buttons["关闭扫码"].tap()
        XCTAssertTrue(app.navigationBars["本次录入完成"].waitForExistence(timeout: 3))
        app.buttons["返回书库"].tap()
        XCTAssertTrue(app.buttons["扫码录书"].firstMatch.waitForExistence(timeout: 3))
    }

    func testContinuousScanSavesWithoutOpeningConfirmationAndCanAddSecondCopy() {
        app.buttons["录入设置"].tap()
        let continuous = app.switches["连续扫描并保存"]
        continuous.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(continuous.value as? String, "1")
        app.buttons["完成"].tap()
        XCTAssertTrue(app.staticTexts["连续扫描"].waitForExistence(timeout: 3))
        inputISBN("9780000000019")
        XCTAssertTrue(app.otherElements["scan.latestResult"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["确认录入"].exists)
        XCTAssertTrue(app.staticTexts["已保存到本机"].exists)
        inputISBN("9780000000019")
        XCTAssertTrue(app.staticTexts["本次已录入 2 册"].waitForExistence(timeout: 5))
        capture("连续扫码-两册已保存资料查询中")
        app.buttons["撤销"].tap()
        XCTAssertTrue(app.staticTexts["本次已录入 1 册"].waitForExistence(timeout: 3))
        capture("连续扫码-撤销最近一册")
        // Remove the other fixture from the guest library as well.
        app.buttons["scan.history"].tap()
        app.buttons["撤销"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["已录入 0 册 · 查询中 0 · 待补资料 0"].exists)
    }
}
