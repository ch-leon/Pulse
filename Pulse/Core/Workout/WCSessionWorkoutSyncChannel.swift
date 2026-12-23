import Foundation
import WatchConnectivity

/// The slice of `WCSession` the phone channel drives — a seam so the
/// activation / re-send logic is unit-testable without touching the real
/// (cross-process) session. `WCSession` conforms for free.
protocol PhoneSyncTransport: AnyObject {
    var activationState: WCSessionActivationState { get }
    func updateApplicationContext(_ applicationContext: [String: Any]) throws
}

extension WCSession: PhoneSyncTransport {}

/// Phone-side real transport. Latest session state goes via
/// `updateApplicationContext` (coalesced, survives unreachability — the watch
/// reconciles to it on reconnect). Commands arrive via `didReceiveMessage`.
final class WCSessionWorkoutSyncChannel: NSObject, WorkoutSyncChannel, WCSessionDelegate {
    private let transport: PhoneSyncTransport
    private var commandHandler: ((WorkoutCommand) -> Void)?
    /// Latest snapshot handed to `send(state:)`, kept so anything sent before
    /// `activate()` completes isn't silently dropped — it is re-sent from
    /// `activationDidCompleteWith` (BAK-229; the first snapshot used to vanish,
    /// leaving the watch on "Open Pulse on your phone" until the next
    /// transition). Main-thread confined: `send` is called from the
    /// `@MainActor` bridge and the delegate callback hops to main.
    private var lastSnapshot: WorkoutSyncSnapshot?
    private let defaults: UserDefaults
    /// Called on the main thread after the watch's list of saved workouts arrives.
    var onRecordings: (() -> Void)?

    /// One for the whole app: the watch often saves its workout after the phone's
    /// workout screen has closed, and `WCSession` has a single delegate.
    static let shared = WCSessionWorkoutSyncChannel(session: .default)

    private init(session: WCSession) {
        self.transport = session
        self.defaults = .standard
        super.init()
        guard WCSession.isSupported() else { return }
        session.delegate = self
        session.activate()
    }

    /// Test seam: inject a mock transport. No real `WCSession` is touched, so
    /// tests stay inert (no activation, no cross-process pushes).
    init(transport: PhoneSyncTransport, defaults: UserDefaults = .standard) {
        self.transport = transport
        self.defaults = defaults
        super.init()
    }

    func send(state: WorkoutSyncSnapshot) {
        lastSnapshot = state
        // updateApplicationContext throws if called before activation; anything
        // buffered here is re-sent once activationDidCompleteWith fires.
        guard transport.activationState == .activated else { return }
        push(state)
    }

    func send(command: WorkoutCommand) { /* phone does not send commands */ }

    func onState(_ handler: @escaping (WorkoutSyncSnapshot) -> Void) { /* phone receives commands, not state */ }

    func onCommand(_ handler: @escaping (WorkoutCommand) -> Void) { commandHandler = handler }

    /// Activation finished — flush the latest snapshot buffered while the
    /// session was still activating. Internal (not the delegate signature) so
    /// tests can drive it without a real `WCSession` (BAK-229).
    func activationCompleted(_ state: WCSessionActivationState) {
        guard state == .activated else { return }
        // Delegate callbacks arrive on an arbitrary thread; hop to main where
        // `lastSnapshot` lives.
        DispatchQueue.main.async { [weak self] in
            guard let self, let snapshot = self.lastSnapshot else { return }
            self.push(snapshot)
        }
    }

    private func push(_ state: WorkoutSyncSnapshot) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? transport.updateApplicationContext(["state": data])
    }

    /// Keep the watch's list of saved workouts, then let the app compare its own.
    func receive(context: [String: Any]) {
        guard let recordings = WatchRecordings(context: context) else { return }
        recordings.store(in: defaults)
        DispatchQueue.main.async { self.onRecordings?() }
    }

    // MARK: WCSessionDelegate
    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        receive(context: context)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message["command"] as? Data,
              let command = try? JSONDecoder().decode(WorkoutCommand.self, from: data) else { return }
        DispatchQueue.main.async { self.commandHandler?(command) }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if state == .activated { receive(context: session.receivedApplicationContext) }
        activationCompleted(state)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
