import AppIntents

/// Abstraction over the live session engine so the intent is testable and the
/// Live Activity never owns state. The controller registers itself here while a
/// session is live.
@MainActor
protocol SkipRestTarget: AnyObject {
    /// Returns once the lock screen has been given the result.
    func afterRest() async
}

/// Fired by the "Skip rest" button on the Live Activity. Routes into the same
/// advance-without-logging transition as the in-app button.
///
/// It has to be a `LiveActivityIntent`: a plain `AppIntent` runs in the widget's own
/// process, where there is no workout and `target` is always nil (#118).
struct SkipRestIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Skip Rest"
    /// Stay in-app context; do not bring the app foreground for this action.
    static var openAppWhenRun: Bool = false

    /// Set by the active controller while a session is live; nil otherwise.
    @MainActor static weak var target: SkipRestTarget?

    /// Clears timers from before iOS closed the app. Skip can be what opened it again.
    @MainActor static var clearing: Task<Void, Never>?

    @MainActor
    func perform() async throws -> some IntentResult {
        // iOS may suspend the app as soon as this returns.
        await Self.target?.afterRest()
        await Self.clearing?.value
        return .result()
    }
}
