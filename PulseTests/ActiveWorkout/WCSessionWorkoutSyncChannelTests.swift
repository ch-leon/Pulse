import XCTest
import WatchConnectivity
@testable import Pulse

// BAK-229 — the phone channel used to drop anything sent before WCSession
// activation completed (the channel is created and sync()'d immediately in
// ActiveWorkoutFlowView.onAppear), leaving the watch on "Open Pulse on your
// phone" until the next transition. The channel now buffers the latest
// snapshot and re-sends it from activationDidCompleteWith. Tests drive the
// injected transport seam — no real (cross-process) WCSession is touched.
final class WCSessionWorkoutSyncChannelTests: XCTestCase {

    /// Mock transport: activation state flips on demand; pushed contexts recorded.
    private final class MockPhoneSyncTransport: PhoneSyncTransport {
        var activationState: WCSessionActivationState = .notActivated
        private(set) var contexts: [[String: Any]] = []
        func updateApplicationContext(_ applicationContext: [String: Any]) throws {
            contexts.append(applicationContext)
        }
    }

    private func snapshot(exercise: String) -> WorkoutSyncSnapshot {
        var s = WorkoutSyncSnapshot.idle
        s.isActive = true
        s.phase = .active
        s.exerciseName = exercise
        return s
    }

    private func decodeState(_ context: [String: Any]) -> WorkoutSyncSnapshot? {
        (context["state"] as? Data)
            .flatMap { try? JSONDecoder().decode(WorkoutSyncSnapshot.self, from: $0) }
    }

    /// The re-send hops to the main queue; wait for that hop to land.
    private func drainMainQueue() {
        let exp = expectation(description: "main queue drained")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1)
    }

    // Before activation completes nothing is pushed (updateApplicationContext
    // would throw) — but the snapshot is buffered, not lost.
    func testSendBeforeActivationPushesNothing() {
        let transport = MockPhoneSyncTransport()
        let channel = WCSessionWorkoutSyncChannel(transport: transport)
        channel.send(state: snapshot(exercise: "Bench"))
        XCTAssertTrue(transport.contexts.isEmpty)
    }

    // Activation completion re-sends the LATEST buffered snapshot, exactly once.
    func testActivationCompletionResendsLatestSnapshot() {
        let transport = MockPhoneSyncTransport()
        let channel = WCSessionWorkoutSyncChannel(transport: transport)
        channel.send(state: snapshot(exercise: "Bench"))
        channel.send(state: snapshot(exercise: "Squat"))   // newest truth pre-activation
        XCTAssertTrue(transport.contexts.isEmpty)

        transport.activationState = .activated
        channel.activationCompleted(.activated)
        drainMainQueue()

        XCTAssertEqual(transport.contexts.count, 1)
        XCTAssertEqual(decodeState(transport.contexts[0])?.exerciseName, "Squat")
    }

    // A completion that did NOT reach .activated re-sends nothing.
    func testFailedActivationResendsNothing() {
        let transport = MockPhoneSyncTransport()
        let channel = WCSessionWorkoutSyncChannel(transport: transport)
        channel.send(state: snapshot(exercise: "Bench"))

        channel.activationCompleted(.inactive)
        drainMainQueue()

        XCTAssertTrue(transport.contexts.isEmpty)
    }

    // With nothing buffered, activation completion pushes nothing.
    func testActivationWithNoBufferedSnapshotPushesNothing() {
        let transport = MockPhoneSyncTransport()
        let channel = WCSessionWorkoutSyncChannel(transport: transport)

        transport.activationState = .activated
        channel.activationCompleted(.activated)
        drainMainQueue()

        XCTAssertTrue(transport.contexts.isEmpty)
    }

    // The watch's list of saved workouts is kept, and the app is told about it (#121).
    func testTheWatchsRecordingsAreKept() async throws {
        let name = "WCSessionWorkoutSyncChannelTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let channel = WCSessionWorkoutSyncChannel(transport: MockPhoneSyncTransport(), defaults: defaults)
        let told = expectation(description: "told once, after the list was kept")
        var recordings = WatchRecordings()
        recordings.saved(from: Date(timeIntervalSince1970: 1_000), to: Date(timeIntervalSince1970: 4_600))
        channel.onRecordings = {
            XCTAssertEqual(WatchRecordings.load(from: defaults), recordings)
            told.fulfill()
        }
        channel.receive(context: [:])                       // nothing received yet
        channel.session(.default, didReceiveApplicationContext: recordings.context)
        await fulfillment(of: [told], timeout: 2)
    }

    // Once activated, sends go straight through (and each carries its payload).
    func testSendAfterActivationPushesImmediately() {
        let transport = MockPhoneSyncTransport()
        let channel = WCSessionWorkoutSyncChannel(transport: transport)
        transport.activationState = .activated

        channel.send(state: snapshot(exercise: "Bench"))

        XCTAssertEqual(transport.contexts.count, 1)
        XCTAssertEqual(decodeState(transport.contexts[0])?.exerciseName, "Bench")
    }
}
