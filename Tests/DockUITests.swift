import XCTest

final class DockUITests: XCTestCase {
    @MainActor
    private func checkBackButton(_ button: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        XCTAssertTrue(button.isHittable)
        XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        XCTAssertFalse(button.waitForExistence(timeout: 2))
    }

    @MainActor
    func testReaderBackButtonLeftEdge() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-testReaderToolbar")
        app.launch()
        checkBackButton(app.buttons["reader.back"], in: app)
    }

    @MainActor
    func testBackButtonLeftEdge() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-testBackButton")
        app.launch()
        checkBackButton(app.buttons["navigation.back"], in: app)
    }

    @MainActor
    func testReaderToolbarTapAreasAndChapterSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-testReaderToolbar")
        app.launch()

        let settings = app.buttons["reader.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        XCTAssertGreaterThanOrEqual(settings.frame.height, 44)
        settings.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["阅读模式"].waitForExistence(timeout: 5))
        settings.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.5)).tap()
        XCTAssertFalse(app.staticTexts["阅读模式"].firstMatch.exists)

        let chapters = app.buttons["reader.chapters"]
        XCTAssertTrue(chapters.isHittable)
        XCTAssertGreaterThanOrEqual(chapters.frame.height, 44)
        chapters.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let nextChapter = app.buttons["reader.chapter.1"]
        XCTAssertTrue(nextChapter.waitForExistence(timeout: 5))
        nextChapter.tap()
        XCTAssertTrue(app.staticTexts["测试第2话"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSwitchingTabsByTappingBesideTheirIcons() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        for destination in ["我的", "书架", "发现"] {
            let search = app.buttons["dock.search"]
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            XCTAssertTrue(app.staticTexts["搜索"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(search.isSelected)

            let tab = app.buttons[destination]
            XCTAssertTrue(tab.isHittable)
            XCTAssertGreaterThanOrEqual(tab.frame.width, 44)
            tab.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()

            let titles = app.staticTexts.matching(identifier: destination)
            XCTAssertTrue(titles.firstMatch.waitForExistence(timeout: 5), destination)
            XCTAssertTrue(titles.allElementsBoundByIndex.contains {
                $0.isHittable && $0.frame.midY < app.frame.midY
            }, destination)
            XCTAssertTrue(tab.isSelected, destination)
        }
    }
}
