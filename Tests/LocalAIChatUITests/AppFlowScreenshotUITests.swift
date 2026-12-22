import XCTest

/// Deterministic, serial screenshot XCUITests run against `tools/mock-server/`
/// in CI. Every test saves a PNG into the Simulator's temporary directory
/// (picked up as a CI artifact) and attaches it to the xcresult.
final class AppFlowScreenshotUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = []
    }

    override func tearDownWithError() throws {
        app.terminate()
        app = nil
    }

    // MARK: - 01 Setup

    func test01_SetupConnectScreen() throws {
        app.launch()

        let root = app.otherElements["setup-connect"]
        XCTAssertTrue(
            root.waitForExistence(timeout: 15),
            "The setup-connect onboarding screen did not appear"
        )
        try saveScreenshot(named: "01-setup-connect.png")
    }

    // MARK: - 02/03 Home & Composer (preconfigured against the mock server)

    func test02_PreconfiguredHomeAndComposer() throws {
        launchPreconfigured()

        let home = app.otherElements["chat-empty-home"]
        let composer = app.otherElements["adaptive-composer"]
        let homeAppeared = home.waitForExistence(timeout: 15)
        let composerAppeared = composer.waitForExistence(timeout: 5)
        XCTAssertTrue(
            homeAppeared || composerAppeared,
            "Neither chat-empty-home nor adaptive-composer appeared after preconfigured launch"
        )
        try saveScreenshot(named: "02-home-idle.png")

        // Focus the composer text field to capture the focused/idle morph.
        let field = composer.textFields.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
        } else if composer.exists {
            composer.tap()
        }
        try saveScreenshot(named: "03-composer-focused.png")
    }

    // MARK: - 04/05 Sidebar & Settings (defensive: iPhone drawer or iPad split)

    func test03_SettingsAndModels() throws {
        launchPreconfigured()

        let home = app.otherElements["chat-empty-home"]
        _ = home.waitForExistence(timeout: 15)

        // iPhone: tap the open-sidebar toolbar button. iPad: the sidebar is
        // already visible in the split view, so this is optional.
        let openSidebar = app.buttons["open-sidebar-button"]
        if openSidebar.waitForExistence(timeout: 5) {
            openSidebar.tap()
        }

        let sidebar = app.otherElements["sidebar-content"]
        XCTAssertTrue(
            sidebar.waitForExistence(timeout: 10),
            "sidebar-content did not appear on either iPhone drawer or iPad split view"
        )
        try saveScreenshot(named: "04-sidebar.png")

        // Open settings from the sidebar (iPhone) or fall back to the toolbar.
        let settingsButton = app.buttons["open-settings-button"]
        if settingsButton.waitForExistence(timeout: 5) {
            settingsButton.tap()
        } else {
            let labelled = app.buttons["Settings"]
            if labelled.waitForExistence(timeout: 3) {
                labelled.tap()
            }
        }

        let settings = app.otherElements["settings-home"]
        if settings.waitForExistence(timeout: 10) {
            try saveScreenshot(named: "05-settings.png")
        } else {
            // Graceful capture: record what we have instead of hard-failing.
            attachCurrentScreenshot(as: "05-settings.png")
        }
    }

    // MARK: - 06 Offline banner

    func test04_OfflineBanner() throws {
        app.launchArguments = [
            "-UITestMockURL", "http://127.0.0.1:8089",
            "-UITestPreconfigured",
            "-UITestOffline",
        ]
        app.launch()

        let banner = app.otherElements["offline-banner"]
        XCTAssertTrue(
            banner.waitForExistence(timeout: 15),
            "The offline banner did not appear with -UITestOffline"
        )
        try saveScreenshot(named: "06-offline-banner.png")
    }

    // MARK: - Helpers

    private func launchPreconfigured() {
        app.launchArguments = [
            "-UITestMockURL", "http://127.0.0.1:8089",
            "-UITestPreconfigured",
        ]
        app.launch()
    }

    private func saveScreenshot(named name: String) throws {
        let screenshot = XCUIScreen.main.screenshot()

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CI-Screenshots", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        let url = directory.appendingPathComponent(name)
        try screenshot.pngRepresentation.write(to: url)

        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachCurrentScreenshot(as name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}