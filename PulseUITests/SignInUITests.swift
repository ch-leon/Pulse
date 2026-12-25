import XCTest

final class SignInUITests: XCTestCase {
    private func launchSignedOut() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiMock", "-uiTestSignedOut"]
        app.launch()
        XCTAssertTrue(app.staticTexts["signIn.title"].waitForExistence(timeout: 10))
        return app
    }

    private func enter(_ email: String, _ password: String, in app: XCUIApplication) {
        let emailField = app.textFields["signIn.email"]
        emailField.tap()
        emailField.typeText(email)
        let passwordField = app.secureTextFields["signIn.password"]
        passwordField.tap()
        passwordField.typeText(password + "\n")
    }

    func testSigningInOpensToday() {
        let app = launchSignedOut()
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.buttons["signIn.submit"].isEnabled)
        enter("alex@example.com", "correct-password", in: app)
        XCTAssertTrue(app.staticTexts["today.greeting"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Today"].exists)
    }

    func testWrongPasswordSaysSoAndStays() {
        let app = launchSignedOut()
        enter("alex@example.com", "nope", in: app)
        XCTAssertTrue(app.staticTexts["signIn.error"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["signIn.email"].value as? String, "alex@example.com")
        XCTAssertFalse(app.tabBars.firstMatch.exists)
    }
}
