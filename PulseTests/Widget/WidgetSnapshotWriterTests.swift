import XCTest
@testable import Pulse

final class WidgetSnapshotWriterTests: XCTestCase {
    private func makeStore() -> WidgetSnapshotStore {
        WidgetSnapshotStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
    }

    func testMapsWorkoutDaySnapshotAndReloads() {
        var reloads = 0
        let store = makeStore()
        let writer = WidgetSnapshotWriter(store: store, reload: { reloads += 1 })
        writer.update(from: .sample, palette: .coastal)
        let s = store.read()
        XCTAssertEqual(s.todayWorkoutName, "Chest & Tris")
        XCTAssertEqual(s.exerciseCount, 7)
        XCTAssertEqual(s.programLabel, "PPL")
        XCTAssertEqual(s.dayLabel, "Day 23")
        XCTAssertEqual(s.streak, 27)
        XCTAssertEqual(s.week.count, 7)
        XCTAssertEqual(s.week.first, WeekCellSnapshot(dayLetter: "M", state: "done"))
        XCTAssertEqual(s.palette, "coastal")
        XCTAssertEqual(s.startRoute, WidgetDeepLink.startToday.url.absoluteString)
        XCTAssertEqual(reloads, 1)
    }

    /// Issue #119: the widget moves to these days without the app being opened.
    func testSavesTheDayAndTheOnesAfterIt() {
        let store = makeStore()
        var today = TodaySnapshot.sample
        today.dayKey = "2026-12-24"
        today.upcoming = [
            UpcomingDay(dayKey: "2026-12-25", card: today.today, week: today.week, streak: 3),
            UpcomingDay(dayKey: "2026-12-26", card: nil, week: today.week, streak: 0),
        ]
        WidgetSnapshotWriter(store: store, reload: {}).update(from: today, palette: .coastal)
        let s = store.read()
        XCTAssertEqual(s.dayKey, "2026-12-24")
        XCTAssertEqual(s.upcoming, [
            WidgetDay(key: "2026-12-25", programLabel: "PPL", dayLabel: "Day 23", workoutName: "Chest & Tris",
                      exerciseCount: 7, week: s.week, streak: 3),
            WidgetDay(key: "2026-12-26", week: s.week, streak: 0),
        ])
    }

    func testMapsRestDaySnapshotToTodayRoute() {
        let store = makeStore()
        let writer = WidgetSnapshotWriter(store: store, reload: {})
        writer.update(from: .restDay, palette: .mint)
        let s = store.read()
        XCTAssertNil(s.todayWorkoutName)
        XCTAssertNil(s.exerciseCount)
        XCTAssertEqual(s.palette, "mint")
        XCTAssertEqual(s.startRoute, WidgetDeepLink.today.url.absoluteString)
    }

    func testRepaintSwapsPaletteKeepingData() {
        let store = makeStore()
        var reloads = 0
        let writer = WidgetSnapshotWriter(store: store, reload: { reloads += 1 })
        writer.update(from: .sample, palette: .coastal)
        writer.repaint(palette: .mint)
        let s = store.read()
        XCTAssertEqual(s.palette, "mint")
        XCTAssertEqual(s.todayWorkoutName, "Chest & Tris")   // data preserved
        XCTAssertEqual(reloads, 2)
    }
}
