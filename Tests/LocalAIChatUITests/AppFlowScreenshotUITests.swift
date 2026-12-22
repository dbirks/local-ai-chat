import XCTest

/// Deterministic, serial screenshot XCUITests run against `tools/mock-server/`
/// in CI. Every test saves a PNG into the Simulator's temporary directory
/// (picked up as a CI artifact) and attaches it to the xcresult.
final class AppFlowScreenshotUITests: XCTestCase {
    // MARK: - 01 Setup

    @MainActor
    func test01_SetupConnectScreen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let root = app.otherElements["setup-connect"]
        let connectButton = app.buttons["setup-connect-button"]
        XCTAssertTrue(
            root.waitForExistence(timeout: 15) || connectButton.waitForExistence(timeout: 5),
            "The setup-connect onboarding screen did not appear"
        )
        try saveScreenshot(named: "01-setup-connect.png")
    }

    // MARK: - 02/03 Home & Composer (preconfigured against the mock server)

    @MainActor
    func test02_PreconfiguredHomeAndComposer() throws {
        continueAfterFailure = false
        let app = launchPreconfigured()

        let home = app.descendants(matching: .any)["chat-empty-home"]
        let composer = app.descendants(matching: .any)["adaptive-composer"]
        let homeAppeared = home.waitForExistence(timeout: 15)
        let composerAppeared = composer.waitForExistence(timeout: 5)
        XCTAssertTrue(
            homeAppeared || composerAppeared,
            "Neither chat-empty-home nor adaptive-composer appeared after preconfigured launch"
        )
        // Wait briefly for initial discovery to light up adaptive composer controls.
        _ = app.buttons["Start live voice"].waitForExistence(timeout: 5)
        try saveScreenshot(named: "02-home-idle.png")

        let field = app.textFields["composer-input"]
        let fallbackField = app.textFields.firstMatch
        let textView = app.textViews.firstMatch
        if field.waitForExistence(timeout: 5) {
            field.tap()
        } else if fallbackField.waitForExistence(timeout: 3) {
            fallbackField.tap()
        } else if textView.waitForExistence(timeout: 3) {
            textView.tap()
        } else if composer.exists {
            composer.tap()
        }
        // Verify the expanded composer card and model chip appear cleanly.
        let modelChip = app.descendants(matching: .any)["composer-model-chip"]
        XCTAssertTrue(
            modelChip.waitForExistence(timeout: 5),
            "Focused composer card did not reveal composer-model-chip"
        )
        try saveScreenshot(named: "03-composer-focused.png")
    }

    // MARK: - 04/05 Sidebar & Settings (defensive: iPhone drawer or iPad split)

    @MainActor
    func test03_SettingsAndModels() throws {
        continueAfterFailure = false
        let app = launchPreconfigured()

        let home = app.otherElements["chat-empty-home"]
        _ = home.waitForExistence(timeout: 15)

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
            try saveScreenshot(named: "05-settings.png")
        }
    }

    // MARK: - 06 Offline banner

    @MainActor
    func test04_OfflineBanner() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITestMockURL", "http://127.0.0.1:8089",
            "-UITestPreconfigured",
            "-UITestOffline",
        ]
        app.launch()

        let banner = app.descendants(matching: .any)["offline-banner"]
        XCTAssertTrue(
            banner.waitForExistence(timeout: 15),
            "The offline banner did not appear with -UITestOffline"
        )
        try saveScreenshot(named: "06-offline-banner.png")
    }

    // MARK: - Helpers

    @MainActor
    private func launchPreconfigured() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITestMockURL", "http://127.0.0.1:8089",
            "-UITestPreconfigured",
        ]
        app.launch()
        return app
    }

    @MainActor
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
}
