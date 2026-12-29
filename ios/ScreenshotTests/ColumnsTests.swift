import XCTest

/// On an open iPhone Duo and an iPad the list and its page stand side by side on every tab: the system may also lay the
/// list over the page. Run by hand on such a screen; skipped on a phone.
/// On an iPad set TEST_RUNNER_COLUMNS_APP=cattivole.Spectra.
///   xcodebuild test -scheme SpectraScreenshots -destination "id=<open iPhone Duo>" -only-testing:SpectraScreenshots/ColumnsTests
final class ColumnsTests: XCTestCase {
    /// The name a tab is saved under, its title, and what its second column says before anything is opened.
    private static let tabs = [
        (saved: "assistant", title: "Checkup", words: "The result of the checkup will be here"),
        (saved: "networks", title: "Wi‑Fi", words: "Choose a network"),
        (saved: "internet", title: "Internet", words: "The details of the connection will be here"),
        (saved: "bluetooth", title: "Bluetooth", words: "Choose a device"),
    ]

    override func setUp() { continueAfterFailure = true }

    // Whether the list was laid over a page depended on the tab the app started on. Apart, so that they can run side by side.
    @MainActor func testStartedOnCheckup() throws { try check(startingOn: "assistant") }
    @MainActor func testStartedOnWiFi() throws { try check(startingOn: "networks") }
    @MainActor func testStartedOnInternet() throws { try check(startingOn: "internet") }
    @MainActor func testStartedOnBluetooth() throws { try check(startingOn: "bluetooth") }

    @MainActor private func check(startingOn start: String) throws {
        // The Store edition is an iPhone app; on an iPad the full one is checked, installed there beforehand.
        let full = ProcessInfo.processInfo.environment["COLUMNS_APP"]
        let app = full.map { XCUIApplication(bundleIdentifier: $0) } ?? XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-screenshotDemo", "YES", "-notifyNewDevices", "NO",
                               "-sensorAdded", "<true/>", "-probeCellular", "<false/>", "-probeViaVpn", "<false/>",
                               "-proTestOverride", "pro", "-lastTab", start]
        app.launch()
        XCTAssertTrue(app.buttons["LAN"].firstMatch.waitForExistence(timeout: 20))
        let screen = app.windows.firstMatch.frame.width
        try XCTSkipIf(screen < 600, "One column here")
        for tab in Self.tabs {
            open(tab.title, in: app)
            let page = app.staticTexts[tab.words]
            // A checkup made earlier takes the place of the words.
            guard page.waitForExistence(timeout: 5) else {
                if tab.saved != "assistant" { XCTFail("Started on \(start): nothing beside the list on \(tab.saved)") }
                continue
            }
            XCTAssertGreaterThanOrEqual(page.frame.minX, min(screen / 2, 480) - 1, "Started on \(start): the list lies over the page on \(tab.saved)")
        }
    }

    /// The tabs of an open iPhone Duo stand in a column at the edge and are no tab bar for the test.
    @MainActor private func open(_ title: String, in app: XCUIApplication) {
        let bar = app.tabBars.buttons[title]
        if bar.exists { return bar.tap() }
        app.buttons.matching(identifier: title).allElementsBoundByIndex.max { $0.frame.minX < $1.frame.minX }?.tap()
    }
}
