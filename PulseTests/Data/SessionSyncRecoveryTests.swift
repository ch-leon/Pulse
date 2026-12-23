import Supabase
import XCTest
@testable import Pulse

/// Issues #143 and #144: a finished workout still reaches the server after a passing
/// problem there, or after its plan was deleted. Uses the real client with a pretend server.
@MainActor
final class SessionSyncRecoveryTests: XCTestCase {
    private let deletedWorkout = UUID()

    override func setUp() async throws { PretendServer.reset() }

    private func writer() throws -> (BufferedSessionWriter, PendingSessionStore) {
        let network = URLSessionConfiguration.ephemeral
        network.protocolClasses = [PretendServer.self]
        let url = try XCTUnwrap(URL(string: "https://sync-test.invalid"))
        let client = SupabaseClient(supabaseURL: url, supabaseKey: "test", options: SupabaseClientOptions(
            db: .init(encoder: SupabaseDecoding.encoder, decoder: SupabaseDecoding.decoder),
            auth: .init(storage: try ReplayAuthStorage(), storageKey: "replay-session", autoRefreshToken: false),
            global: .init(session: URLSession(configuration: network))))
        let store = PendingSessionStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString))
        return (BufferedSessionWriter(wrapping: SupabaseSessionWriter(client: client), store: store,
                                      monitor: MockConnectivityMonitor(isOnline: true)), store)
    }

    private func session(workout: UUID? = UUID()) -> WorkoutSession {
        WorkoutSession(workoutID: workout, workoutName: "Push", startedAt: .now, endedAt: .now, sets: [])
    }

    // MARK: - #144

    func testAPassingServerProblemLeavesTheSessionWaiting() async throws {
        let answers = [
            (503, #"{"code":"PGRST002","message":"Could not query the database"}"#),
            (500, #"{"code":"57014","message":"canceling statement due to statement timeout"}"#),
            (401, #"{"code":"PGRST301","message":"JWT expired"}"#),
            (429, #"{"message":"API rate limit exceeded"}"#),
            (502, "<html>Bad gateway</html>")
        ]
        for (status, body) in answers {
            PretendServer.reset()
            let (writer, store) = try writer()
            store.enqueue(session())
            PretendServer.sessionsAnswer = (status, body)
            await writer.flushPending()
            XCTAssertEqual([store.pendingCount, store.quarantinedCount], [1, 0], "\(status) \(body)")

            PretendServer.sessionsAnswer = nil      // the server recovers
            await writer.flushPending()
            XCTAssertTrue(store.isEmpty, "synced by itself after \(status)")
        }
    }

    func testARefusedSessionIsStillSetAside() async throws {
        for (status, body) in [(400, #"{"code":"23514","message":"violates check constraint"}"#),
                               (403, #"{"code":"42501","message":"violates row-level security policy"}"#),
                               (413, "<html>Too large</html>")] {
            PretendServer.reset()
            let (writer, store) = try writer()
            store.enqueue(session())
            PretendServer.sessionsAnswer = (status, body)
            await writer.flushPending()
            XCTAssertEqual([store.pendingCount, store.quarantinedCount], [0, 1], "\(status) \(body)")
            XCTAssertNotNil(writer.lastFlushError)
        }
    }

    func testAPassingProblemWithOneSessionDoesNotHoldUpTheNext() async throws {
        let (writer, store) = try writer()
        let slow = session(), next = session()
        store.enqueue(slow)
        store.enqueue(next)
        PretendServer.timesOut = slow.id
        await writer.flushPending()
        XCTAssertEqual(store.all().map(\.id), [slow.id])
        XCTAssertEqual(PretendServer.saved.map(\.id), [next.id])
    }

    // MARK: - #143

    func testASessionWhoseWorkoutWasDeletedIsSavedWithoutTheLink() async throws {
        let (writer, store) = try writer()
        let session = session(workout: deletedWorkout)
        PretendServer.deletedWorkout = deletedWorkout
        try await writer.save(session)
        XCTAssertTrue(store.isEmpty)
        XCTAssertEqual(PretendServer.saved, [.init(id: session.id, workout: nil, name: "Push")])
    }

    func testOneAlreadySetAsideSyncsOnRetry() async throws {
        let (writer, store) = try writer()
        let session = session(workout: deletedWorkout)
        store.enqueue(session)
        store.quarantine(id: session.id)
        PretendServer.deletedWorkout = deletedWorkout
        await writer.retryQuarantined()
        XCTAssertTrue(store.isEmpty)
        XCTAssertEqual(store.quarantinedCount, 0)
        XCTAssertEqual(PretendServer.saved.map(\.id), [session.id])
    }

    func testTheLinkIsKeptWhenTheWorkoutStillExists() async throws {
        let (writer, store) = try writer()
        PretendServer.sessionsAnswer = (403, #"{"code":"42501","message":"violates row-level security policy"}"#)
        do { try await writer.save(session()); XCTFail("The server refused it for another reason") } catch {
            XCTAssertEqual((error as? PostgrestError)?.code, "42501")
        }
        XCTAssertEqual(store.pendingCount, 1)
        XCTAssertEqual(PretendServer.attempts, 1, "not sent again without the link")
    }
}

/// Answers like the database: it refuses a session that points to a deleted workout.
private final class PretendServer: URLProtocol {
    struct Saved: Equatable { let id: UUID; let workout: UUID?; let name: String? }
    private struct Row: Decodable { let id: UUID; let workout_id: UUID?; let workout_name: String? }

    nonisolated(unsafe) static var sessionsAnswer: (Int, String)?
    nonisolated(unsafe) static var deletedWorkout: UUID?
    nonisolated(unsafe) static var timesOut: UUID?
    nonisolated(unsafe) static var saved: [Saved] = []
    nonisolated(unsafe) static var attempts = 0

    static func reset() {
        (sessionsAnswer, deletedWorkout, timesOut, saved, attempts) = (nil, nil, nil, [], 0)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let (status, body) = url.lastPathComponent == "workouts" ? workouts(url) : sessions()
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func workouts(_ url: URL) -> (Int, String) {
        let gone = Self.deletedWorkout.map { url.query?.contains($0.uuidString) == true } ?? false
        return (200, gone ? "[]" : #"[{"id":"\#(UUID().uuidString)"}]"#)
    }

    private func sessions() -> (Int, String) {
        Self.attempts += 1
        if let answer = Self.sessionsAnswer { return answer }
        guard let row = try? JSONDecoder().decode(Row.self, from: sentBody) else { return (400, #"{"message":"?","code":"22P02"}"#) }
        if row.id == Self.timesOut { return (500, #"{"code":"57014","message":"statement timeout"}"#) }
        if let workout = row.workout_id, workout == Self.deletedWorkout {
            return (403, #"{"code":"42501","message":"violates row-level security policy"}"#)
        }
        Self.saved.append(Saved(id: row.id, workout: row.workout_id, name: row.workout_name))
        return (201, "")
    }

    /// `URLSession` hands a body over as a stream.
    private var sentBody: Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4_096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return data
    }
}
