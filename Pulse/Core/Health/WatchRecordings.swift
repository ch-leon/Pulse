import Foundation

/// The workouts the watch has saved to Apple Health. The watch sends this list to the
/// phone, which then removes its own copy of the same workout (#121).
struct WatchRecordings: Codable, Equatable {
    struct Recording: Codable, Equatable {
        let start: Date
        let end: Date
    }

    private(set) var recordings: [Recording] = []

    /// Call only once Health has the workout. A recording that is lost is never listed,
    /// so the phone keeps its copy.
    mutating func saved(from start: Date, to end: Date) {
        recordings = Array((recordings + [Recording(start: start, end: end)]).suffix(20))
    }

    /// Whether the watch's copy can stand in for a workout. It can't when the watch
    /// joined too late to cover half of it, or recorded for long before or after it.
    func cover(from start: Date, to end: Date) -> Bool {
        let own = recordings.filter { $0.start < end && $0.end > start }
        let spare: TimeInterval = 30 * 60
        guard !own.isEmpty,
              own.allSatisfy({ $0.start >= start - spare && $0.end <= end + spare }) else { return false }
        let recorded = own.reduce(0) { $0 + min($1.end, end).timeIntervalSince(max($1.start, start)) }
        return recorded >= end.timeIntervalSince(start) / 2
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
