import Foundation
import XCTest

final class SmokeUITests: XCTestCase {
    func testSmokeHomeCapturesScreenshot() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let root = app.otherElements["smoke-root"]
        XCTAssertTrue(
            root.waitForExistence(timeout: 10),
            "The smoke-root accessibility element did not appear"
        )

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CI-Screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        let screenshot = XCUIScreen().screenshot()
        guard let png = screenshot.pngRepresentation else {
            XCTFail("Could not capture the smoke-home screenshot")
            return
        }

        let url = directory.appendingPathComponent("smoke-home.png")
        do {
            try png.write(to: url)
        } catch {
            XCTFail("Could not save smoke-home.png: \(error)")
        }

        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "smoke-home.png"
        add(attachment)
    }
}
