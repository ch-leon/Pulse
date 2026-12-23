import Foundation

/// A `SessionWriter` decorator that mirrors a successfully-saved session to Apple
/// Health as an `HKWorkout` (Phase 3). It sits *inside* the `BufferedSessionWriter`
/// so the export runs exactly once, only after the canonical save succeeds:
///
///   BufferedSessionWriter → HealthExportingSessionWriter → (Supabase)SessionWriter
///
/// The export is strictly best-effort: a Health failure is swallowed and never
/// propagates, so it can't fail — or cause a re-buffer of — a workout the user has
/// already finished. Gated by a device-level opt-in (`HealthSyncPreference`) and by
/// Health availability, and skipped for a session with no end time.
///
/// The watch saves the same workout with its heart rate and calories. The phone can't
/// know in advance whether that will succeed, so it saves its own copy anyway and
/// removes it once the watch says it has one (#121).
@MainActor
final class HealthExportingSessionWriter: SessionWriter {
    private let inner: any SessionWriter
    private let health: any HealthService
    private let isEnabled: () -> Bool
    private let defaults: UserDefaults

    /// A copy this phone saved to Health.
    private struct Copy: Codable { let id: UUID; let start: Date; let end: Date }
    private static let copiesKey = "health.phoneCopies"

    private var copies: [Copy] {
        get {
            defaults.data(forKey: Self.copiesKey)
                .flatMap { try? JSONDecoder().decode([Copy].self, from: $0) } ?? []
        }
        set { defaults.set(try? JSONEncoder().encode(Array(newValue.suffix(20))), forKey: Self.copiesKey) }
    }

    init(wrapping inner: any SessionWriter,
         health: any HealthService,
         isEnabled: @escaping () -> Bool = { HealthSyncPreference.isWorkoutSyncEnabled },
         defaults: UserDefaults = .standard) {
        self.inner = inner
        self.health = health
        self.isEnabled = isEnabled
        self.defaults = defaults
    }

    func save(_ session: WorkoutSession) async throws {
        try await inner.save(session)            // canonical save wins first; may throw
        guard isEnabled(), health.isAvailable, let end = session.endedAt,
              !WatchRecordings.load(from: defaults).cover(from: session.startedAt, to: end) else { return }
        do {
            guard let id = try await health.saveWorkout(start: session.startedAt, end: end) else { return }
            copies.append(Copy(id: id, start: session.startedAt, end: end))
            await removeCopiesTheWatchHas()   // its list may have arrived in the meantime
        } catch {
            print("[Pulse] Health workout export failed (ignored): \(error)")
        }
    }

    /// Call whenever the watch's list may have changed. A copy that can't be removed now
    /// is tried again next time.
    func removeCopiesTheWatchHas() async {
        let recorded = WatchRecordings.load(from: defaults)
        for copy in copies where recorded.cover(from: copy.start, to: copy.end) {
            do {
                try await health.deleteWorkout(id: copy.id)
                copies.removeAll { $0.id == copy.id }
            } catch {
                print("[Pulse] Removing a duplicate Health workout failed (ignored): \(error)")
            }
        }
    }
}
