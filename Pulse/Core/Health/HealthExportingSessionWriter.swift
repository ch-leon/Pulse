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
/// Health availability, and skipped for a session with no end time or one the watch
/// recorded, whose copy has the heart rate and calories.
@MainActor
final class HealthExportingSessionWriter: SessionWriter {
    private let inner: any SessionWriter
    private let health: any HealthService
    private let isEnabled: () -> Bool
    private let recordedByWatch: (_ start: Date, _ end: Date) -> Bool

    init(wrapping inner: any SessionWriter,
         health: any HealthService,
         isEnabled: @escaping () -> Bool = { HealthSyncPreference.isWorkoutSyncEnabled },
         recordedByWatch: @escaping (_ start: Date, _ end: Date) -> Bool = {
             WatchRecordings.load().cover(from: $0, to: $1)
         }) {
        self.inner = inner
        self.health = health
        self.isEnabled = isEnabled
        self.recordedByWatch = recordedByWatch
    }

    func save(_ session: WorkoutSession) async throws {
        try await inner.save(session)            // canonical save wins first; may throw
        guard isEnabled(), health.isAvailable, let end = session.endedAt,
              !recordedByWatch(session.startedAt, end) else { return }
        do {
            try await health.saveWorkout(start: session.startedAt, end: end)
        } catch {
            print("[Pulse] Health workout export failed (ignored): \(error)")
        }
    }
}
