import XCTest

final class ViewerControlsTests: XCTestCase {
    @MainActor
    private func logFailure() {
        if testRun?.hasSucceeded == false {
            print(XCUIApplication().debugDescription)
            print(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.debugDescription)
        }
    }

    @MainActor
    func testViewerButtonsDoNotTogglePhotoControls() {
        defer { logFailure() }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-serverAddress", "http://127.0.0.1:8090",
            "-serverFallbackAddress", "http://127.0.0.1:8090"
        ]
        app.launch()
        let phone = app.buttons["Телефон"]
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        phone.tap()
        // Если grant через simctl не прижился, приложение показывает системный
        // алерт Photos; он может быть в иерархии приложения или SpringBoard.
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allowLabels = ["Allow Full Access", "Allow Access to All Photos", "Разрешить весь доступ", "Разрешить"]
        alertLoop: for host in [app, system] {
            for label in allowLabels {
                let button = host.alerts.buttons[label]
                if button.waitForExistence(timeout: 1) {
                    button.tap()
                    break alertLoop
                }
            }
        }
        let tile = app.descendants(matching: .any)
            .matching(identifier: "library.phoneAsset").firstMatch
        guard tile.waitForExistence(timeout: 10) else {
            let empty = app.staticTexts["Медиатека пуста"]
            let denied = app.staticTexts["Нет доступа к фотографиям"]
            XCTFail("Ячейка телефона не появилась. Пуста: \(empty.exists), нет доступа: \(denied.exists)")
            return
        }
        tile.tap()
        let back = app.buttons["viewer.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 3))
        center.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 3))

        let adjust = app.buttons["viewer.adjust"]
        adjust.tap()
        XCTAssertTrue(app.staticTexts["Только для просмотра"].waitForExistence(timeout: 3))
        adjust.tap()
        app.buttons["viewer.menu"].tap()
        XCTAssertTrue(app.buttons["Добавить в альбом"].waitForExistence(timeout: 3))
        center.tap()

        // Tap inside the glass but clear of the actual chevron glyph.
        back.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5)).tap()
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        XCTAssertFalse(back.exists)
    }
}
