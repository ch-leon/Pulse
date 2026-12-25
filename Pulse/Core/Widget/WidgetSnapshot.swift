import Foundation

/// View-ready read-model the app writes to the shared App Group and the
/// `PulseWidgets` extension renders from (BAK-19). The widget never touches a
/// repository or Supabase — it only decodes this snapshot. Mirrors the Today
/// projection (`TodaySnapshot`); `nil` `todayWorkoutName` means a rest / no-workout
/// day. Cross-compiled into both the app and the widget target.
struct WeekCellSnapshot: Codable, Equatable {
    var dayLetter: String       // "M"
    var state: String           // "done" | "today" | "plan" | "rest" (WeekDayCell.State.rawValue)
}

/// What the widget shows on a later day if the app isn't opened before then.
struct WidgetDay: Codable, Equatable {
    var key: String                     // "2026-12-24"
    var programLabel: String?
    var dayLabel: String?
    var workoutName: String?            // nil = rest / no workout
    var exerciseCount: Int?
    var week: [WeekCellSnapshot]
    var streak: Int
}

struct WidgetSnapshot: Codable, Equatable {
    var palette: String                 // Palette.rawValue — "coastal" | "mint"
    var generatedAt: Date
    var programLabel: String?           // "PPL" — nil if no program
    var dayLabel: String?               // "Day 23"
    var todayWorkoutName: String?       // nil = rest / no workout today
    var exerciseCount: Int?             // nil on a rest day
    var week: [WeekCellSnapshot]        // exactly 7 when valid
    var streak: Int
    var startRoute: String              // deep link the widget taps into
    /// The day this was saved for, as "2026-12-24", so a flight east can't make it look
    /// like the next one. Older builds saved neither this nor the days after it.
    var dayKey: String?
    var upcoming: [WidgetDay]?
    /// Past the last saved day. Only ever set on a copy to show, so it isn't saved.
    var isOutOfDate = false

    private enum CodingKeys: String, CodingKey {
        case palette, generatedAt, programLabel, dayLabel, todayWorkoutName, exerciseCount,
             week, streak, startRoute, dayKey, upcoming
    }

    /// Completed days this week.
    var doneCount: Int { week.filter { $0.state == "done" }.count }
    /// Planned (non-rest) days — matches the Today progress rule.
    var plannedCount: Int { week.filter { $0.state != "rest" }.count }
    var isRestDay: Bool { todayWorkoutName == nil }
    /// A corrupt/partial week (not exactly 7 cells) is treated as invalid → fallback.
    var hasValidWeek: Bool { week.count == 7 }

    /// The line above the workout, and what stands in for it when there is none.
    var eyebrow: String {
        if isOutOfDate { return "PULSE" }
        return isRestDay ? "REST DAY" : "TODAY · \(programLabel ?? "")"
    }
    var noWorkoutMessage: String { isOutOfDate ? "Open to refresh." : "Recover." }

    /// What to show on `date`: the day this was saved, one of the days saved with it,
    /// or nothing about training, opening Today rather than starting a workout.
    func showing(on date: Date, calendar: Calendar) -> WidgetSnapshot {
        let key = calendar.dayKey(for: date)
        guard key != (dayKey ?? calendar.dayKey(for: generatedAt)) else { return self }
        let day = upcoming?.first { $0.key == key }
        var copy = self
        copy.upcoming = nil
        copy.isOutOfDate = day == nil
        copy.programLabel = day?.programLabel
        copy.dayLabel = day?.dayLabel
        copy.todayWorkoutName = day?.workoutName
        copy.exerciseCount = day?.exerciseCount
        copy.week = day?.week ?? week.map { WeekCellSnapshot(dayLetter: $0.dayLetter, state: "rest") }
        copy.streak = day?.streak ?? 0
        copy.startRoute = (copy.isRestDay ? WidgetDeepLink.today : .startToday).url.absoluteString
        return copy
    }
}

extension WidgetSnapshot {
    /// Fixed sample used by the widget placeholder, the gallery preview and the store
    /// fallback. Its date is long past, so the fallback shows as out of date.
    static let sample = WidgetSnapshot(
        palette: "coastal",
        generatedAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
        programLabel: "PPL",
        dayLabel: "Day 23",
        todayWorkoutName: "Chest & Tris",
        exerciseCount: 7,
        week: [
            WeekCellSnapshot(dayLetter: "M", state: "done"),
            WeekCellSnapshot(dayLetter: "T", state: "done"),
            WeekCellSnapshot(dayLetter: "W", state: "done"),
            WeekCellSnapshot(dayLetter: "T", state: "today"),
            WeekCellSnapshot(dayLetter: "F", state: "plan"),
            WeekCellSnapshot(dayLetter: "S", state: "rest"),
            WeekCellSnapshot(dayLetter: "S", state: "rest"),
        ],
        streak: 27,
        startRoute: WidgetDeepLink.startToday.url.absoluteString)

    /// Rest-day sample (no workout today).
    static let restSample = WidgetSnapshot(
        palette: "coastal",
        generatedAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
        programLabel: "PPL",
        dayLabel: nil,
        todayWorkoutName: nil,
        exerciseCount: nil,
        week: sample.week,
        streak: 27,
        startRoute: WidgetDeepLink.today.url.absoluteString)

    /// All-rest week — `plannedCount == 0` (gauge divide-by-zero guard).
    static let allRestSample = WidgetSnapshot(
        palette: "coastal",
        generatedAt: Date(timeIntervalSinceReferenceDate: 800_000_000),
        programLabel: nil,
        dayLabel: nil,
        todayWorkoutName: nil,
        exerciseCount: nil,
        week: Array(repeating: WeekCellSnapshot(dayLetter: "R", state: "rest"), count: 7),
        streak: 0,
        startRoute: WidgetDeepLink.today.url.absoluteString)
}
