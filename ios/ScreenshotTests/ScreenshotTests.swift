import XCTest

/// Walks the main screens of the App Store edition in one language and saves a PNG of each to SHOT_DIR (passed as
/// TEST_RUNNER_SHOT_DIR by Tools/screenshots.sh). The network, the sensor, Bluetooth, the connection check and the
/// traceroute are made up (`ScreenshotDemo`), so nobody's provider, address or neighbours get published; the speed test
/// and the certificates are real.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!
    private var lang = "en"
    private var outDir = URL(fileURLWithPath: NSTemporaryDirectory())
    /// Display size in the file name ("6.3-", "6.9-"), so both sets share a folder.
    private var prefix = ""

    /// The order of the tabs with a sensor added.
    private enum Tab: Int { case checkup, wifi, lan, internet, bluetooth }

    override func setUp() {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        lang = env["SHOT_LANG"] ?? "en"
        prefix = env["SHOT_PREFIX"] ?? ""
        outDir = URL(fileURLWithPath: env["SHOT_DIR"] ?? NSTemporaryDirectory()).appendingPathComponent(lang == "ru" ? "ru" : "en-US")
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    private func launch(pro: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang == "ru" ? "ru_RU" : "en_US",
                               "-screenshotDemo", "YES", "-notifyNewDevices", "NO", "-sensorAdded", "<true/>",
                               // Without Wi-Fi on the Mac the app would switch its checks to the mobile network.
                               "-probeCellular", "<false/>", "-probeViaVpn", "<false/>",
                               "-proTestOverride", pro ? "pro" : "newUser"]
        app.launch()
    }

    private func t(_ ru: String, _ en: String) -> String { lang == "ru" ? ru : en }

    private func shot(_ name: String) {
        sleep(1)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: outDir.appendingPathComponent("\(prefix)\(name).png"))
    }

    private func open(_ tab: Tab) {
        app.tabBars.buttons.element(boundBy: tab.rawValue).tap()
        sleep(1)
    }

    private func scrollTo(_ element: XCUIElement, swipes: Int = 10) {
        for _ in 0..<swipes where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable)
    }

    private func scan() {
        open(.lan)
        let scan = app.buttons[t("Сканировать", "Scan")]
        if scan.waitForExistence(timeout: 5) { scan.tap() }
        XCTAssertTrue(app.staticTexts["TL-WR841N"].firstMatch.waitForExistence(timeout: 15))
    }

    func testNetwork() {
        launch()
        scan()
        shot("1-network")
        let router = app.staticTexts["TL-WR841N"].firstMatch
        scrollTo(router)
        router.tap()
        sleep(1)
        shot("2-device")
        app.navigationBars.buttons[t("Сводка", "Summary")].firstMatch.tap()
        // Time for Apple's model to write, where the simulator has it.
        sleep(25)
        // No model can write here (the app in Russian without Ministral): no picture of the explanation why.
        if !app.buttons[t("Движок и модель…", "Engine and model…")].exists { shot("4-assistant") }
    }

    func testLink() {
        launch()
        open(.internet)
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("http://mybank-secure-login.top/verify-account?id=4821")
        app.navigationBars.buttons[t("Готово", "Done")].tap()
        // Two buttons say "Check"; the first is the connection's.
        let check = app.buttons.matching(identifier: t("Проверить", "Check")).element(boundBy: 1)
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        check.tap()
        XCTAssertTrue(app.staticTexts["mybank-secure-login.top"].waitForExistence(timeout: 5))
        shot("3-link")
    }

    func testAccess() {
        launch()
        open(.internet)
        app.buttons[t("Проверить", "Check")].firstMatch.tap()
        sleep(8)
        shot("5-internet")
    }

    func testTrace() {
        launch()
        open(.internet)
        let trace = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t("Трассировка", "Traceroute"))).firstMatch
        scrollTo(trace)
        trace.tap()
        let target = app.textFields.firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        if let old = target.value as? String, !old.isEmpty {
            target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        target.typeText("example.org\n")
        // The map tiles load from Apple.
        sleep(8)
        shot("6-trace")
    }

    func testSpeed() {
        launch()
        open(.internet)
        let speed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t("Тест скорости", "Speed test"))).firstMatch
        scrollTo(speed)
        speed.tap()
        let start = app.buttons[t("Запустить", "Start")]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        sleep(26)
        shot("7-speed")
    }

    func testRadios() {
        launch()
        open(.bluetooth)
        sleep(4)
        shot("8-bluetooth")
        open(.wifi)
        sleep(6)
        shot("9-wifi")
    }

    /// The Pro sheet, for the In-App Purchase's review screenshot.
    func testPaywall() {
        launch(pro: false)
        scan()
        app.navigationBars.buttons[t("Сводка", "Summary")].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Spectra Pro"].firstMatch.waitForExistence(timeout: 5))
        // The price comes from the App Store.
        let buy = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", t("Открыть Pro за", "Unlock Pro for"))).firstMatch
        XCTAssertTrue(buy.waitForExistence(timeout: 15) && buy.isHittable)
        sleep(3)
        shot("pro")
    }
}
