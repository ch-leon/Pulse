import XCTest

/// The per-workout Settings sheet (BAK-63), opened from the Workout-Detail gear and
/// the editor `⋯` overflow. Runs against the in-memory mock world.
final class WorkoutSettingsUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock"]
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 5))
        return app
    }

    func testOpenSettingsFromDetailGearAndChangeRest() {
        let app = launch()
        let push = app.buttons["workout.Push"]
        XCTAssertTrue(push.waitForExistence(timeout: 5))
        push.tap()
        app.buttons["workoutDetail.settings"].tap()

        let rest = app.staticTexts["settings.rest.value"]
        XCTAssertTrue(rest.waitForExistence(timeout: 5))
        XCTAssertEqual(rest.label, "Default")               // Push has no per-workout override
        app.buttons["settings.rest.stepper.inc"].tap()      // Default → 105s (90 + 15)
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '105s'"), object: rest)
        wait(for: [updated], timeout: 3)

        app.buttons["settings.repeat-day-3"].tap()          // toggle a weekday (persists)

        // Issue #110: a workout started straight after closing the sheet uses the new rest.
        app.buttons["sheet-close"].tap()
        XCTAssertTrue(rest.waitForNonExistence(timeout: 5))
        app.buttons["workoutDetail.start"].tap()
        XCTAssertTrue(app.buttons["pre.begin"].waitForExistence(timeout: 5))
        app.buttons["pre.begin"].tap()
        XCTAssertTrue(app.buttons["active.log"].waitForExistence(timeout: 5))
        app.buttons["active.log"].tap()
        XCTAssertTrue(app.staticTexts["OF 1:45"].waitForExistence(timeout: 5))
    }

    func testOpenSettingsFromEditorOverflow() {
        let app = launch()
        let push = app.buttons["workout.Push"]
        XCTAssertTrue(push.waitForExistence(timeout: 5))
        push.tap()
        app.buttons["workoutDetail.edit"].tap()             // → editor
        let overflow = app.buttons["builder-overflow"]
        XCTAssertTrue(overflow.waitForExistence(timeout: 5))
        overflow.tap()                                       // → settings sheet
        XCTAssertTrue(app.staticTexts["settings.rest.value"].waitForExistence(timeout: 5))
    }

    // Issue #110: closing the sheet used to reload the workout over unsaved edits.
    func testClosingSettingsKeepsAnUnsavedName() {
        let app = launch()
        let push = app.buttons["workout.Push"]
        XCTAssertTrue(push.waitForExistence(timeout: 5))
        push.tap()
        app.buttons["workoutDetail.edit"].tap()
        let name = app.textFields["workout-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("7")                                   // a digit isn't autocorrected
        let edited = name.value as? String
        XCTAssertNotEqual(edited, "Push")

        app.buttons["builder-overflow"].tap()
        let more = app.buttons["settings.rest.stepper.inc"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        app.buttons["sheet-close"].tap()
        XCTAssertTrue(app.staticTexts["settings.rest.value"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, edited)
    }
}
