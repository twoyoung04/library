import XCTest

/// Capture real screens from the isolated simulator seeded by prepare_screenshots.py.
/// The shipping app has no screenshot mode or bundled demonstration library.
final class StoreScreenshotTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testHomeSearchInteraction() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.buttons["shelf.openSearch"].tap()
        let field = app.textFields["shelf.searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        if app.buttons["Continue"].exists { app.buttons["Continue"].tap() }
        XCTAssertTrue(app.staticTexts["最近搜索"].exists)
        if app.buttons["清空最近搜索"].exists { app.buttons["清空最近搜索"].tap() }
        capture(app, "home-search-keyboard")
        field.typeText("SearchFixture987")
        XCTAssertEqual(field.value as? String, "SearchFixture987")
        field.typeText("\n")
        app.buttons["关闭搜索"].tap()
        XCTAssertTrue(app.buttons["shelf.openSearch"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.tabBars.buttons["设置"].exists)
        app.terminate()
        app.launch()
        app.buttons["shelf.openSearch"].tap()
        let recent = app.buttons.containing(.staticText, identifier: "SearchFixture987").firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 3))
        capture(app, "home-search-recent")
        recent.tap()
        XCTAssertEqual(field.value as? String, "SearchFixture987")
        app.buttons["清除搜索"].tap()
        XCTAssertTrue(app.staticTexts["最近搜索"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        app.buttons["清空最近搜索"].tap()
        XCTAssertFalse(app.buttons.containing(.staticText, identifier: "SearchFixture987").firstMatch.exists)
        app.buttons["关闭搜索"].tap()
        app.buttons["筛选与排序"].tap()
        XCTAssertTrue(app.navigationBars["筛选与排序"].waitForExistence(timeout: 3))
        app.buttons["完成"].tap()
    }

    func testHomeSearchBookNavigation() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        try XCTSkipUnless(app.staticTexts["红楼梦"].waitForExistence(timeout: 3),
                          "Requires the isolated screenshot-library.json fixture.")
        app.buttons["shelf.openSearch"].tap()
        let field = app.textFields["shelf.searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        if app.buttons["Continue"].exists { app.buttons["Continue"].tap() }
        field.typeText("9787020002207")
        XCTAssertTrue(app.staticTexts["红楼梦"].waitForExistence(timeout: 3))
        capture(app, "home-search-results")
        app.staticTexts["红楼梦"].tap()
        XCTAssertTrue(app.navigationBars["图书详情"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "9787020002207")
        app.buttons["清除搜索"].tap()
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "9787020002207").firstMatch.exists)
        app.buttons["清空最近搜索"].tap()
        app.buttons["关闭搜索"].tap()
    }

    func testSignedInAccountRedesign() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["ACCOUNT_UI_ALLOW_UNBIND"] == "1",
                         "Run only on a simulator signed in to an explicitly provisioned, disposable UI-test account.")
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["设置"].tap()
        app.buttons["账号"].tap()
        try XCTSkipUnless(app.buttons["退出账号"].waitForExistence(timeout: 5),
                         "Sign in with email or Apple before running this account-management test.")
        let email = app.buttons["account.method.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 15), "Login must finish without a cloud-sync confirmation.")
        XCTAssertTrue(email.label.contains("已绑定"))
        XCTAssertTrue(app.buttons["account.method.apple"].label.contains("已绑定"),
                      "The fixture must retain Apple login after email is unbound.")
        XCTAssertTrue(app.buttons["退出账号"].exists)
        app.swipeUp()
        XCTAssertTrue(app.buttons["注销账号"].exists)
        capture(app, "07-account-bindings")
        email.tap()
        XCTAssertTrue(app.buttons["解绑邮箱"].waitForExistence(timeout: 3))
        capture(app, "08-unbind-confirmation")
        app.buttons["取消"].tap()
        email.tap()
        app.buttons["解绑邮箱"].tap()
        let unbound = NSPredicate(format: "label CONTAINS %@", "去绑定")
        expectation(for: unbound, evaluatedWith: email)
        waitForExpectations(timeout: 10)
        capture(app, "09-account-unbound")
        email.tap()
        XCTAssertTrue(app.navigationBars["绑定邮箱"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["account.email"].exists)
        XCTAssertFalse(app.navigationBars["验证账号"].exists)
        capture(app, "10-bind-email-directly")
        app.buttons["取消"].tap()
        app.buttons["account.method.apple"].tap()
        XCTAssertTrue(app.buttons["解绑Apple"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["解绑Apple"].isEnabled,
                       "Apple must remain linked while it is the last available login method.")
        app.buttons["取消"].tap()
        app.buttons["退出账号"].tap()
        XCTAssertTrue(app.buttons["登录"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(springboard.icons["书隅"].waitForExistence(timeout: 5))
        XCTAssertTrue(springboard.icons["书隅"].isHittable)
        let home = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        home.name = "11-home-screen-icon"
        home.lifetime = .keepAlways
        add(home)
    }
    func testAccountLoginRedesign() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.tabBars.buttons["设置"].tap()
        app.buttons["账号"].tap()
        try XCTSkipUnless(app.buttons["登录"].waitForExistence(timeout: 3), "Only run login UI checks on a guest simulator.")
        app.buttons["登录"].tap()
        let email = app.textFields["account.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["登录书隅"].exists)
        XCTAssertFalse(app.buttons["使用原用户名和密码"].exists)
        XCTAssertFalse(app.textFields["输入原用户名"].exists)
        XCTAssertTrue(app.secureTextFields["account.password"].exists)
        XCTAssertTrue(app.buttons["注册账号"].exists)
        XCTAssertTrue(app.buttons["设置或重置密码"].exists)
        let action = app.buttons["account.primaryAction"]
        XCTAssertFalse(action.isEnabled)
        email.tap()
        email.typeText("reader@example.org")
        XCTAssertFalse(action.isEnabled)
        app.buttons["完成"].firstMatch.tap()
        capture(app, "06-email-login")
        app.buttons["邮箱验证码"].tap()
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertTrue(action.isEnabled)
        app.buttons["注册账号"].tap()
        XCTAssertTrue(app.staticTexts["注册账号"].exists)
        app.buttons["返回登录"].tap()
        app.buttons["设置或重置密码"].tap()
        XCTAssertTrue(app.staticTexts["设置或重置密码"].exists)
        // This UI check intentionally does not send email or authenticate a real account.
        app.buttons["取消"].tap()
        XCTAssertTrue(app.navigationBars["账号"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["开启同步"].exists)
    }

    func testCaptureStoreScreens() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let firstBook = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "红楼梦")).firstMatch
        try XCTSkipUnless(firstBook.waitForExistence(timeout: 5),
                          "Only run captures on the dedicated, seeded App Store simulator.")

        capture(app, "01-library")
        firstBook.tap()
        XCTAssertTrue(app.navigationBars["图书详情"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["人民文学出版社"].waitForExistence(timeout: 5))
        capture(app, "02-book-detail")
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["筛选与排序"].tap()
        XCTAssertTrue(app.navigationBars["筛选与排序"].waitForExistence(timeout: 3))
        capture(app, "03-filter-sort")
        app.buttons["完成"].tap()
        app.tabBars.buttons["设置"].tap()
        XCTAssertTrue(app.buttons["高级"].waitForExistence(timeout: 3))
        capture(app, "04-settings")
        app.buttons["高级"].tap()
        XCTAssertTrue(app.buttons["导出到文件"].waitForExistence(timeout: 3))
        capture(app, "05-backup")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// Run on an isolated guest simulator seeded with release/screenshot-library.json.
final class DeviceAdaptationTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testSelectionAndUnsavedDraftSurviveRotation() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        try XCTSkipUnless(app.staticTexts["红楼梦"].waitForExistence(timeout: 5), "Requires isolated fixture library.")
        app.staticTexts["红楼梦"].firstMatch.tap()
        XCTAssertTrue(app.scrollViews["book.detail.content"].waitForExistence(timeout: 5))
        app.buttons["编辑"].tap()
        let title = app.textFields.matching(NSPredicate(format: "label CONTAINS %@", "书名")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        if let text = title.value as? String { title.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count)) }
        title.typeText("旋转后保留的草稿")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(title.value as? String, "旋转后保留的草稿")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "adaptation-landscape-draft"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertEqual(title.value as? String, "旋转后保留的草稿")
        app.buttons["取消"].tap()
        XCTAssertTrue(app.scrollViews["book.detail.content"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["红楼梦"].firstMatch.exists)
    }

    func testScannerControlsRemainReachableAfterRotation() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["扫码录书"].firstMatch.tap()
        XCTAssertTrue(app.buttons["手动输入"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["手动输入"].isHittable)
        app.buttons["手动输入"].tap()
        let alert = app.alerts["输入 ISBN"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["取消"].tap()
        app.buttons["录入设置"].tap()
        XCTAssertTrue(app.switches["连续扫描并保存"].waitForExistence(timeout: 3))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["完成"].isHittable)
        app.buttons["完成"].tap()
        app.buttons["关闭扫码"].tap()
        XCTAssertTrue(app.buttons["shelf.openSearch"].waitForExistence(timeout: 3))
    }
}
