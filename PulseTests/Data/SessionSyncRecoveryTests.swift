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

    private func session(workout: UUID? = UUID(), sets: [SessionSet] = []) -> WorkoutSession {
        WorkoutSession(workoutID: workout, workoutName: "Push", startedAt: .now, endedAt: .now, sets: sets)
    }

    // MARK: - #144

    func testAPassingServerProblemLeavesTheSessionWaiting() async throws {
        let answers = [
            (503, #"{"code":"PGRST002","message":"Could not query the database"}"#),
            (500, #"{"code":"57014","message":"canceling statement due to statement timeout"}"#),
            (401, #"{"code":"PGRST301","message":"JWT expired"}"#),
            (429, #"{"message":"API rate limit exceeded"}"#),
            (400, #"{"code":"","details":null,"hint":null,"message":""}"#),     // right after a crash
            (500, #"{"code":"XX000","message":"internal error"}"#),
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

    func testEveryKindOfPassingProblemIsRecognised() {
        for code in ["PGRST000", "PGRST301", "08006", "53300", "57P01", "58030", "XX000", "40001", "25006", "55P03"] {
            XCTAssertFalse(SaveClassification.isRefusal(PostgrestError(code: code, message: "")), code)
        }
        for code in ["22P02", "23503", "23514", "42501", "PGRST204"] {
            XCTAssertTrue(SaveClassification.isRefusal(PostgrestError(code: code, message: "")), code)
        }
        XCTAssertFalse(SaveClassification.isRefusal(AuthError.sessionMissing), "the login, not the workout")
        XCTAssertFalse(SaveClassification.isRefusal(CancellationError()))
        XCTAssertFalse(SaveClassification.isRefusal(URLError(.secureConnectionFailed)))
    }

    // MARK: - #143

    func testASessionWhoseWorkoutWasDeletedIsSavedWithoutTheLink() async throws {
        // Refused by the ownership rule, or by the link itself if the delete lands mid-save.
        for code in ["42501", "23503"] {
            PretendServer.reset()
            let (writer, store) = try writer()
            let set = SessionSet(exerciseID: UUID(), order: 0, reps: 8, weight: 20, type: .working)
            let session = session(workout: deletedWorkout, sets: [set])
            (PretendServer.deletedWorkout, PretendServer.deletedCode) = (deletedWorkout, code)
            try await writer.save(session)
            XCTAssertTrue(store.isEmpty)
            XCTAssertEqual(PretendServer.saved, [.init(id: session.id, workout: nil, name: "Push")])
            XCTAssertTrue(PretendServer.sets.contains(set.id.uuidString), "its sets are saved too")
        }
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
    nonisolated(unsafe) static var deletedCode = "42501"
    nonisolated(unsafe) static var timesOut: UUID?
    nonisolated(unsafe) static var saved: [Saved] = []
    nonisolated(unsafe) static var attempts = 0
    nonisolated(unsafe) static var sets = ""

    static func reset() {
        (sessionsAnswer, deletedWorkout, timesOut, saved, attempts) = (nil, nil, nil, [], 0)
        (deletedCode, sets) = ("42501", "")
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let (status, body) = switch url.lastPathComponent {
        case "workouts": workouts(url)
        case "session_sets": sessionSets()
        default: sessions()
        }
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

    private func sessionSets() -> (Int, String) {
        Self.sets += String(decoding: sentBody, as: UTF8.self)
        return (201, "")
    }

    private func sessions() -> (Int, String) {
        Self.attempts += 1
        if let answer = Self.sessionsAnswer { return answer }
        guard let row = try? JSONDecoder().decode(Row.self, from: sentBody) else { return (400, #"{"message":"?","code":"22P02"}"#) }
        if row.id == Self.timesOut { return (500, #"{"code":"57014","message":"statement timeout"}"#) }
        if let workout = row.workout_id, workout == Self.deletedWorkout {
            return (403, #"{"code":"\#(Self.deletedCode)","message":"refused"}"#)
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
