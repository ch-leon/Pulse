import Foundation

/// Pure timeline logic for the widget (BAK-19), kept out of the WidgetKit
/// extension so it's unit-testable from the app test target. `PulseProvider`
/// maps these into WidgetKit `TimelineEntry`s.
struct WidgetTimelineEntry: Equatable {
    let date: Date
    let snapshot: WidgetSnapshot
}

enum WidgetTimeline {
    /// One entry for now and one for each later midnight, until the saved days run
    /// out. The day is checked every time: iOS asks again at midnight, when the saved
    /// snapshot is still the one from the day before.
    static func entries(snapshot: WidgetSnapshot, now: Date,
                        calendar: Calendar = .training(in: .current)) -> [WidgetTimelineEntry] {
        var result: [WidgetTimelineEntry] = []
        var date = now
        while true {
            let shown = snapshot.showing(on: date, calendar: calendar)
            result.append(WidgetTimelineEntry(date: date, snapshot: shown))
            guard !shown.isOutOfDate, let midnight = nextMidnight(after: date, calendar: calendar) else { return result }
            date = midnight
        }
    }

    /// When WidgetKit should request the next timeline — the upcoming midnight.
    static func nextRefresh(after now: Date, calendar: Calendar = .training(in: .current)) -> Date {
        nextMidnight(after: now, calendar: calendar) ?? now.addingTimeInterval(3600)
    }

    private static func nextMidnight(after now: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(after: now,
                          matching: DateComponents(hour: 0, minute: 0, second: 0),
                          matchingPolicy: .nextTime)
    }
}
