import Foundation

/// The single source of derived workout math. `StatsRepository` and
/// `PRRepository` call this — no screen or repo reimplements volume / 1RM /
/// PR / streak. All day-bucketing uses the injected calendar (default
/// `Calendar.training`, device-local, Monday-start) per product decisions.
enum WorkoutAnalytics {

    /// Working, AMRAP and to-failure sets count toward volume and PRs once they
    /// have at least one rep. Warmups and dropsets don't.
    static func counts(_ set: SessionSet) -> Bool { set.countsAsDirectWorkingSet }

    /// reps × total load, or 0 for non-counting sets.
    static func setVolume(_ set: SessionSet) -> Double {
        counts(set) ? Double(set.reps) * set.totalLoad : 0
    }

    static func sessionVolume(_ session: WorkoutSession) -> Double {
        session.sets.reduce(0) { $0 + setVolume($1) }
    }

    /// Epley: weight × (1 + reps / 30). One rep returns the bar weight.
    static func estimatedOneRepMax(weight: Double, reps: Int) -> Double {
        guard reps > 1 else { return weight }
        return weight * (1 + Double(reps) / 30)
    }

    /// Uses the total load, so 30 kg per hand and 60 kg total score the same and
    /// changing how a lift is logged can't create or hide a record.
    static func estimatedOneRepMax(_ set: SessionSet) -> Double {
        estimatedOneRepMax(weight: set.totalLoad, reps: set.reps)
    }

    /// Best counting set by estimated 1RM (warmups excluded). `nil` if none.
    static func bestSet(in sets: [SessionSet]) -> SessionSet? {
        sets.filter(counts)
            .max { estimatedOneRepMax($0) < estimatedOneRepMax($1) }
    }

    /// Heaviest counting-set weight as logged (warmups excluded). `nil` if no counting sets.
    static func topWorkingWeight(in sets: [SessionSet]) -> Double? {
        sets.filter(counts).map(\.weight).max()
    }

    /// Total counting-set volume across the given sets (warmups excluded).
    static func volume(of sets: [SessionSet]) -> Double {
        sets.reduce(0) { $0 + setVolume($1) }
    }

    /// Start of a stats range window ending at `now` — `nil` for `.all` (no
    /// window). The single home of range→date math; the Stats and PR repos
    /// previously each carried a private copy (BAK-231).
    static func windowStart(_ range: StatRange, now: Date = Date(),
                            calendar: Calendar = .training) -> Date? {
        switch range {
        case .d7:   return calendar.date(byAdding: .day, value: -7, to: now)
        case .d30:  return calendar.date(byAdding: .day, value: -30, to: now)
        case .m3:   return calendar.date(byAdding: .month, value: -3, to: now)
        case .year: return calendar.date(byAdding: .year, value: -1, to: now)
        case .all:  return nil
        }
    }

    /// Consecutive scheduled training days with a logged workout, ending at `asOf`.
    /// Each day's plan comes from `ScheduleResolver`, the rule Today uses, so
    /// dated entries, weekdays and rolling cycles all count. Rest and unplanned
    /// days neither break nor extend it, and today can't break it until it is over.
    static func streak(entries: [Date: DayPlan], workouts: [Workout], cycle: RollingCycle?,
                       sessions: [WorkoutSession], asOf: Date,
                       calendar: Calendar = .training) -> Int {
        let logged = Dictionary(grouping: sessions.filter { $0.endedAt != nil && !$0.sets.isEmpty }) {
            calendar.startOfDay(for: $0.startedAt)
        }
        let done = entries.compactMap { day, plan -> Date? in
            if case .done = plan { return day }
            return nil
        }
        guard let first = (Array(logged.keys) + done).min() else { return 0 }
        let today = calendar.startOfDay(for: asOf)
        var streak = 0
        var day = today
        while day >= first {
            let trained = logged[day] ?? []
            // Asked as of that day, a cycle answers with the plan it showed then.
            // That day's own sessions are enough: which workout was due is irrelevant.
            switch ScheduleResolver.plan(for: day, entry: entries[day], workouts: workouts,
                                         calendar: calendar, cycle: cycle, sessions: trained, today: day) {
            case .done?:
                streak += 1
            case .workout?:
                if !trained.isEmpty { streak += 1 } else if day < today { return streak }
            case .rest?, nil:
                break
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = calendar.startOfDay(for: previous)
        }
        return streak
    }

    /// Start of the chart bucket holding `date`: its day, week or month.
    static func bucketStart(for date: Date, range: StatRange, calendar: Calendar = .training) -> Date {
        switch range {
        case .d7, .d30:
            return calendar.startOfDay(for: date)
        case .m3:
            return calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date))!
        case .year, .all:
            return calendar.date(from: calendar.dateComponents([.year, .month], from: date))!
        }
    }

    /// Volume per day, week or month, oldest first. `rangeStart` numbers 3M weeks
    /// from the start of the window (see `bucketLabel`).
    static func volumePoints(for sessions: [WorkoutSession], range: StatRange, rangeStart: Date? = nil,
                             calendar: Calendar = .training) -> [VolumePoint] {
        var totals: [Date: Double] = [:]
        for session in sessions {
            totals[bucketStart(for: session.startedAt, range: range, calendar: calendar), default: 0]
                += sessionVolume(session)
        }
        return totals.map { start, volume in
            VolumePoint(date: start,
                        label: bucketLabel(for: start, range: range, rangeStart: rangeStart, calendar: calendar),
                        volume: volume)
        }
        .sorted { $0.date < $1.date }
    }

    /// Per-session best estimated 1RM for one exercise, oldest → newest — the
    /// e1RM trend series (BAK-240). One point per session that has at least one
    /// counting set of the exercise; zero-weight (bodyweight) bests yield a 0
    /// e1RM and are skipped so an all-bodyweight history reads as "no trend"
    /// (mirrors the Personal Best card, which also hides for bodyweight).
    static func e1rmPoints(for exerciseID: Exercise.ID,
                           sessions: [WorkoutSession],
                           calendar: Calendar = .training) -> [E1RMPoint] {
        sessions.compactMap { session -> E1RMPoint? in
            let sets = session.sets.filter { $0.exerciseID == exerciseID }
            guard let best = bestSet(in: sets) else { return nil }
            let e1rm = estimatedOneRepMax(best)
            guard e1rm > 0 else { return nil }
            return E1RMPoint(sessionID: session.id,
                             date: session.startedAt,
                             label: dayMonthLabel(for: session.startedAt, calendar: calendar),
                             e1rm: e1rm)
        }
        .sorted { $0.date < $1.date }
    }

    /// "d/M" caption for per-session charts. Fixed locale (`en_US_POSIX`) so it
    /// reads identically regardless of device language — the Stats repos'
    /// exercise-history labels use this too (single source of truth).
    static func dayMonthLabel(for date: Date, calendar: Calendar = .training) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d/M"
        return f.string(from: date)
    }

    /// Bucket a date into a label string for chart axes. Labels are fixed-locale
    /// (`en_US_POSIX`) so they read identically regardless of device language.
    /// - 7D/30D: "Mon", "Tue" … (day abbreviation)
    /// - 3M: "W1", "W2" … (week number relative to `rangeStart` when given —
    ///   counts straight across a year boundary; otherwise the absolute
    ///   calendar week-of-year for the injected calendar)
    /// - YR/ALL: "Jan", "Feb" … (month abbreviation)
    static func bucketLabel(for date: Date, range: StatRange,
                            rangeStart: Date? = nil,
                            calendar: Calendar = .training) -> String {
        let fmt = DateFormatter()
        fmt.calendar = calendar
        fmt.timeZone = calendar.timeZone
        fmt.locale = Locale(identifier: "en_US_POSIX")
        switch range {
        case .d7, .d30:
            fmt.dateFormat = "EEE"
        case .m3:
            guard let rangeStart else {
                return "W\(calendar.component(.weekOfYear, from: date))"
            }
            // Number of whole weeks from the range start's week to this date's
            // week; +1 so the first bucket reads "W1". Counting between
            // week-start dates avoids the W52→W1 reset at the year boundary.
            func weekStart(_ d: Date) -> Date {
                calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d))!
            }
            let weeks = calendar.dateComponents([.weekOfYear],
                                                from: weekStart(rangeStart),
                                                to: weekStart(date)).weekOfYear ?? 0
            return "W\(weeks + 1)"
        case .year, .all:
            fmt.dateFormat = "MMM"
        }
        return fmt.string(from: date)
    }
}
