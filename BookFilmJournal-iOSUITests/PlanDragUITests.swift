import XCTest

final class PlanDragUITests: XCTestCase {
    func testDragPlanFolderToLastPosition() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing-plan"]
        app.launch()

        let planTab = app.buttons["tab-plan"]
        XCTAssertTrue(planTab.waitForExistence(timeout: 8))
        planTab.tap()

        let first = app.buttons["plan-folder-AAAAAAAA-0000-4000-8000-000000000001"]
        let last = app.buttons["plan-folder-AAAAAAAA-0000-4000-8000-000000000003"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(last.waitForExistence(timeout: 8))

        for _ in 0..<2 {
            first.press(forDuration: 1.2, thenDragTo: last, withVelocity: .slow, thenHoldForDuration: 1)
            Thread.sleep(forTimeInterval: 1.5)
            let moved = app.buttons["plan-folder-AAAAAAAA-0000-4000-8000-000000000001"]
            if moved.exists, moved.frame.minY > last.frame.minY { return }
        }
        let moved = app.buttons["plan-folder-AAAAAAAA-0000-4000-8000-000000000001"]
        XCTAssertTrue(moved.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(moved.frame.minY, last.frame.minY)
    }
}
