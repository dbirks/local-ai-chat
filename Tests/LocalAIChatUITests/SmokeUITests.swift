import Foundation
import XCTest

final class SmokeUITests: XCTestCase {
    @MainActor
    func testSmokeHomeCapturesScreenshot() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let root = app.otherElements["setup-connect"]
        let connectButton = app.buttons["setup-connect-button"]
        XCTAssertTrue(
            root.waitForExistence(timeout: 10) || connectButton.waitForExistence(timeout: 5),
            "The setup-connect onboarding screen did not appear"
        )

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CI-Screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let screenshot = XCUIScreen.main.screenshot()
        let png = screenshot.pngRepresentation

        let url = directory.appendingPathComponent("setup-connect.png")
        do {
            try png.write(to: url)
        } catch {
            XCTFail("Could not save setup-connect.png: \(error)")
        }

        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "setup-connect.png"
        add(attachment)
    }
}
