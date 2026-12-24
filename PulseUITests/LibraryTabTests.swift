import XCTest

final class LibraryTabTests: XCTestCase {
    private func openLibrary() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock"]   // pin to the in-memory mock world
        app.launch()
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["library.h1"].waitForExistence(timeout: 5))
        return app
    }

    // AC1/AC2 — header, chips, and the folders section render. The mock world
    // seeds one folder ("Push Pull Legs") shown under FOLDERS with a stable,
    // name-based row identifier.
    func testHeaderChipsAndFolders() {
        let app = openLibrary()
        XCTAssertTrue(app.buttons["chip.all"].exists)
        XCTAssertTrue(app.buttons["chip.exercises"].exists)
        XCTAssertTrue(app.buttons["folder.Push Pull Legs"].waitForExistence(timeout: 5))
    }

    // AC6/AC3 — Browse exercises (and the Exercises chip) shows the grouped catalog.
    func testBrowseExercisesShowsCatalog() {
        let app = openLibrary()
        app.buttons["chip.exercises"].tap()
        XCTAssertTrue(app.staticTexts["Bench Press"].waitForExistence(timeout: 5))
    }

    // AC5 — tapping a folder opens its detail screen.
    func testFolderOpensDetail() {
        let app = openLibrary()
        let folder = app.buttons["folder.Push Pull Legs"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.tap()
        XCTAssertTrue(app.staticTexts["folderDetail.title"].waitForExistence(timeout: 5))
    }

    // Issue #109 — the sample folder holds a program whose workouts are filed elsewhere.
    // The warning names them, and confirming removes the folder.
    func testDeletingAFolderWarnsAboutItsProgramsWorkouts() {
        let app = openLibrary()
        let folder = app.buttons["folder.Push Pull Legs"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.press(forDuration: 1.2)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let alert = app.alerts["Delete folder?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let warning = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "from its programs kept outside this folder"))
        XCTAssertTrue(warning.firstMatch.exists)
        alert.buttons["Delete"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: folder)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
    }

    // AC7/AC8 — the Create chooser opens and launches the guided create wizard
    // (BAK-59 — the wizard replaces the old single-screen builder).
    func testCreateChooserRoutesToCreateWizard() {
        let app = openLibrary()
        app.buttons["library.create"].tap()
        let workout = app.buttons["create.workout"]
        XCTAssertTrue(workout.waitForExistence(timeout: 5))
        workout.tap()
        XCTAssertTrue(app.textFields["wizard.name"].waitForExistence(timeout: 5))
    }

    // AC7 — the Create chooser dismisses via its close control.
    func testCreateChooserCloses() {
        let app = openLibrary()
        app.buttons["library.create"].tap()
        XCTAssertTrue(app.buttons["create.workout"].waitForExistence(timeout: 5))
        app.buttons["create.close"].tap()
        XCTAssertFalse(app.buttons["create.workout"].waitForExistence(timeout: 2))
    }
}
