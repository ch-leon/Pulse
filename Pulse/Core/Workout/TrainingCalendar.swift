import Foundation

extension Calendar {
    /// Day and week boundaries for training data: the phone's own time zone, with
    /// weeks starting on Monday (product decisions). Fixed until the app restarts.
    /// Screens hold days as moments, and one held at midnight before a flight west
    /// falls on the day before in the new zone, so an edit would change the wrong day.
    static let training = Calendar.training(in: .current)

    static func training(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2 // Monday
        return calendar
    }

    /// The day as "2026-06-16", the form schedule entries are saved in. A day
    /// carries no time zone, so it stays the same date wherever it is read.
    func dayKey(for date: Date) -> String {
        let day = dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// The start of a day saved by `dayKey(for:)`.
    func day(fromKey key: String) -> Date? {
        let parts = key.split(separator: "-").map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2] else { return nil }
        return date(from: DateComponents(year: year, month: month, day: day))
    }
}
