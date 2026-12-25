import XCTest
@testable import Pulse

final class WidgetTimelineTests: XCTestCase {
    private let calendar = Calendar.training(in: TimeZone(identifier: "Australia/Brisbane")!)
    private var thursday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9))! }

    /// Saved on Thursday the 24th, with a workout on Friday and a rest day on Saturday.
    private func saved() -> WidgetSnapshot {
        var snapshot = WidgetSnapshot.sample
        snapshot.generatedAt = thursday
        snapshot.upcoming = [
            WidgetDay(key: "2026-12-25", programLabel: "PPL", dayLabel: "Day 23", workoutName: "Legs",
                      exerciseCount: 5, week: week(today: 4), streak: 0),
            WidgetDay(key: "2026-12-26", week: week(today: nil), streak: 0),
        ]
        return snapshot
    }

    private func week(today: Int?) -> [WeekCellSnapshot] {
        (0..<7).map { WeekCellSnapshot(dayLetter: "D", state: $0 == today ? "today" : "plan") }
    }

    private func entries(_ snapshot: WidgetSnapshot, at now: Date) -> [WidgetTimelineEntry] {
        WidgetTimeline.entries(snapshot: snapshot, now: now, calendar: calendar)
    }

    private func midnight(_ days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: thursday))!
    }

    func testEachSavedDayStartsAtItsMidnight() {
        let result = entries(saved(), at: thursday)
        XCTAssertEqual(result.map(\.date), [thursday, midnight(1), midnight(2), midnight(3)])
        XCTAssertEqual(result.map(\.snapshot.todayWorkoutName), ["Chest & Tris", "Legs", nil, nil])
        XCTAssertEqual(result.map(\.snapshot.isOutOfDate), [false, false, false, true])
        XCTAssertEqual(result[1].snapshot.week, week(today: 4))
        XCTAssertEqual(result[1].snapshot.startRoute, WidgetDeepLink.startToday.url.absoluteString)
        XCTAssertEqual(result[2].snapshot.noWorkoutMessage, "Recover.")
    }

    /// iOS asks for a new timeline at midnight and gets the snapshot from the day before.
    func testAskingAgainAfterMidnightDoesNotShowYesterday() {
        let result = entries(saved(), at: midnight(1))
        XCTAssertEqual(result.first?.snapshot.todayWorkoutName, "Legs")
        XCTAssertEqual(result.map(\.date), [midnight(1), midnight(2), midnight(3)])
    }

    func testPastTheSavedDaysItOpensTodayAndClaimsNothing() {
        let result = entries(saved(), at: midnight(9))
        XCTAssertEqual(result.count, 1)
        let shown = result[0].snapshot
        XCTAssertTrue(shown.isOutOfDate)
        XCTAssertNil(shown.todayWorkoutName)
        XCTAssertEqual(shown.eyebrow, "PULSE")
        XCTAssertEqual(shown.startRoute, WidgetDeepLink.today.url.absoluteString)
        XCTAssertEqual(shown.doneCount, 0)
        XCTAssertEqual(shown.streak, 0)
        XCTAssertTrue(shown.hasValidWeek)
    }

    /// Saved at 21:30 in Los Angeles, read at 09:00 the next day in New York.
    func testAFlightEastStillMovesToTheNextDay() {
        let west = Calendar.training(in: TimeZone(identifier: "America/Los_Angeles")!)
        let east = Calendar.training(in: TimeZone(identifier: "America/New_York")!)
        var snapshot = saved()
        snapshot.generatedAt = west.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 21, minute: 30))!
        snapshot.dayKey = "2026-12-24"
        let landed = east.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 9))!
        XCTAssertEqual(snapshot.showing(on: landed, calendar: east).todayWorkoutName, "Legs")
    }

    /// Saved by a build that didn't keep later days.
    func testAnOlderSnapshotIsStillReadAndGoesOutOfDateAtMidnight() throws {
        var old = saved()
        old.upcoming = nil
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("upcoming"))
        let read = try JSONDecoder().decode(WidgetSnapshot.self, from: data)
        XCTAssertEqual(entries(read, at: thursday).map(\.snapshot.isOutOfDate), [false, true])
    }

    func testTheSampleIsNeverPassedOffAsToday() {
        XCTAssertEqual(entries(.sample, at: thursday).map(\.snapshot.isOutOfDate), [true])
    }

    func testNextRefreshIsUpcomingMidnight() {
        XCTAssertEqual(WidgetTimeline.nextRefresh(after: thursday, calendar: calendar), midnight(1))
    }
}
