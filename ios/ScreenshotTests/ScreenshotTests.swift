import XCTest

/// Walks the main screens of the App Store edition in one language and saves a PNG of each to SHOT_DIR (passed as
/// TEST_RUNNER_SHOT_DIR by Tools/screenshots.sh). The network, the sensor, Bluetooth, the connection check and the
/// traceroute are made up (`ScreenshotDemo`), so nobody's provider, address or neighbours get published; the map and
/// the price of Pro come from Apple.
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

    /// What the system asks about on the way.
    private func allow() {
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            let answer = home.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Однократно", "Allow Once", "OK", "ОК", "Разрешить", "Allow"])).firstMatch
            guard answer.waitForExistence(timeout: 3) else { return }
            answer.tap()
        }
    }

    /// First on the page of the store: the room is looked through while the check is on, and what came of it.
    func testHotel() {
        launch()
        open(.checkup)
        let row = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", t("Отель или съёмное жильё", "Hotel or rental"))).firstMatch
        scrollTo(row)
        row.tap()
        let start = app.buttons[t("Проверить эту сеть и Bluetooth", "Check this network and Bluetooth")]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        allow()
        let looked = app.buttons.matching(identifier: t("Осмотрено", "Looked"))
        XCTAssertTrue(looked.firstMatch.waitForExistence(timeout: 10))
        for index in 0..<2 { looked.element(boundBy: index).tap() }
        app.swipeDown(velocity: .slow)
        // The scroll bar goes out.
        sleep(1)
        shot("02-room")
        XCTAssertTrue(app.staticTexts[t("Осмотрите комнату сами", "Look around the room yourself")].exists)
        let result = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", t("Есть похожее на камеру", "Something here looks like a camera"))).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 160))
        app.swipeDown(velocity: .fast)
        sleep(2)
        shot("01-hotel")
    }

    func testCheckup() {
        launch()
        open(.checkup)
        app.buttons[t("Осмотреть", "Start")].firstMatch.tap()
        let on = app.buttons[t("Продолжить", "Continue")]
        if on.waitForExistence(timeout: 5) { on.tap() }
        allow()
        let mine = app.buttons[t("Да, моя", "Yes, it is mine")]
        if mine.waitForExistence(timeout: 10) { mine.tap() }
        let verdict = app.buttons.containing(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", t("Есть что исправить", "Something needs fixing"), t("Кое-что стоит исправить", "A few things are worth fixing"))).firstMatch
        XCTAssertTrue(verdict.waitForExistence(timeout: 90))
        verdict.tap()
        sleep(1)
        shot("03-checkup")
    }

    func testNetwork() {
        launch()
        scan()
        shot("04-network")
        let router = app.staticTexts["TL-WR841N"].firstMatch
        scrollTo(router)
        router.tap()
        sleep(1)
        shot("05-device")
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
        shot("06-link")
    }

    func testAccess() {
        launch()
        open(.internet)
        app.buttons[t("Проверить", "Check")].firstMatch.tap()
        sleep(8)
        shot("08-internet")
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
        let map = app.maps.firstMatch
        XCTAssertTrue(map.exists)
        // Sometimes the list stops below it.
        if map.frame.minY < 120 {
            app.swipeDown(velocity: .slow)
            sleep(2)
        }
        shot("09-trace")
    }

    func testRadios() {
        launch()
        open(.bluetooth)
        sleep(4)
        shot("07-bluetooth")
        open(.wifi)
        sleep(6)
        shot("10-wifi")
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
