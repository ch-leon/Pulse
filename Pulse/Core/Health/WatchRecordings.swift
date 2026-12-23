import Foundation

/// The workouts the watch has recorded in Apple Health. The watch sends this list to
/// the phone, which uses it to avoid saving a second copy of the same workout (#121).
/// Each device keeps its own copy, because the phone may save a workout hours later.
struct WatchRecordings: Codable, Equatable {
    struct Recording: Codable, Equatable {
        let start: Date
        /// Nil until the watch has saved it.
        var end: Date?
    }

    private(set) var recordings: [Recording] = []

    /// Only one recording runs at a time, so an older one still open was lost when the
    /// watch app stopped.
    mutating func began(at date: Date) {
        discardUnsaved()
        recordings = Array((recordings + [Recording(start: date)]).suffix(20))
    }

    mutating func saved(at date: Date) {
        guard let last = recordings.indices.last, recordings[last].end == nil else { return }
        recordings[last].end = date
    }

    mutating func discardUnsaved() { recordings.removeAll { $0.end == nil } }

    /// Whether the watch recorded at least half of a workout. When it joined later than
    /// that, its copy would be too short to stand in for the whole workout.
    func cover(from start: Date, to end: Date) -> Bool {
        let recorded = recordings.reduce(0) { total, recording in
            // One still open belongs to this workout only if it began during it.
            if recording.end == nil, recording.start < start { return total }
            let overlap = min(recording.end ?? end, end).timeIntervalSince(max(recording.start, start))
            return total + max(0, overlap)
        }
        return recorded > 0 && recorded >= end.timeIntervalSince(start) / 2
    }

    // MARK: - Keeping and sending the list

    private static let key = "health.watchRecordings"

    static func load(from defaults: UserDefaults = .standard) -> WatchRecordings {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WatchRecordings.self, from: $0) }
            ?? WatchRecordings()
    }

    func store(in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    /// The message the watch sends, and what the phone makes of one.
    var context: [String: Any] {
        (try? JSONEncoder().encode(self)).map { ["recordings": $0] } ?? [:]
    }

    init() {}

    init?(context: [String: Any]) {
        guard let data = context["recordings"] as? Data,
              let decoded = try? JSONDecoder().decode(WatchRecordings.self, from: data) else { return nil }
        self = decoded
    }
}
