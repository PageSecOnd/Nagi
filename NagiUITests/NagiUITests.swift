import XCTest

final class NagiUITests: XCTestCase {
    @MainActor func testNewDownload() {
        let app = XCUIApplication()
        app.launch()
        let button = app.buttons["addDownload"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 12))
        button.tap()
        XCTAssertTrue(app.buttons["startDownload"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["startDownload"].isEnabled)
    }
}
