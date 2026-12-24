import XCTest
import AppIntents
@testable import Pulse

final class SkipRestIntentTests: XCTestCase {
    @MainActor
    override func tearDown() {
        SkipRestIntent.target = nil // static target must not leak across tests
        SkipRestIntent.clearing = nil
        super.tearDown()
    }

    @MainActor
    func testPerformCallsAfterRestOnTarget() async throws {
        let spy = SkipRestTargetSpy()
        SkipRestIntent.target = spy

        let intent = SkipRestIntent()
        _ = try await intent.perform()

        XCTAssertEqual(spy.afterRestCallCount, 1)
    }

    /// Issue #118: any other kind of intent runs in the widget's process, without a workout.
    func testItRunsInTheAppsProcess() {
        XCTAssertTrue((SkipRestIntent() as Any) is any LiveActivityIntent)
    }

    /// Skip opened a closed app: iOS may suspend it as soon as the action ends.
    @MainActor
    func testPerformWaitsForOldTimersToBeCleared() async throws {
        var cleared = false
        SkipRestIntent.clearing = Task {
            try? await Task.sleep(for: .milliseconds(50))
            cleared = true
        }
        _ = try await SkipRestIntent().perform()
        XCTAssertTrue(cleared)
    }

    @MainActor
    func testPerformIsNoOpWhenNoTarget() async throws {
        SkipRestIntent.target = nil
        let intent = SkipRestIntent()
        _ = try await intent.perform() // must not crash
    }
}

/// Test double for the target the intent routes into.
@MainActor
final class SkipRestTargetSpy: SkipRestTarget {
    private(set) var afterRestCallCount = 0
    func afterRest() { afterRestCallCount += 1 }
}
