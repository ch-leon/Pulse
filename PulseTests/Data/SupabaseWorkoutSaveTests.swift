import Supabase
import XCTest
@testable import Pulse
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Issues #107 and #110: what the live repository sends when a workout is saved. An
/// existing workout keeps its program and settings; only a new one is sent whole.
@MainActor
final class SupabaseWorkoutSaveTests: XCTestCase {
    private let workout = Workout(name: "Push", weekdays: [2], order: 0, exercises: [], notes: "Belt on")
    private let active = UUID()

    override func tearDown() async throws { WorkoutRequests.shared.reset() }

    private func repository(stored: Bool, hasPrograms: Bool = true) throws -> SupabaseWorkoutRepository {
        WorkoutRequests.shared.reset(storedWorkout: stored ? workout.id : nil,
                                     programs: hasPrograms ? [(UUID(), false), (active, true)] : [])
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WorkoutRequestProtocol.self]
        let url = try XCTUnwrap(URL(string: "https://workout-test.invalid"))
        return SupabaseWorkoutRepository(client: SupabaseClient(
            supabaseURL: url, supabaseKey: "test", options: SupabaseClientOptions(
                db: .init(encoder: SupabaseDecoding.encoder, decoder: SupabaseDecoding.decoder),
                auth: .init(storage: try ReplayAuthStorage(), storageKey: "replay-session", autoRefreshToken: false),
                global: .init(session: URLSession(configuration: config)))))
    }

    func testAnExistingWorkoutIsUpdatedInItsOwnProgram() async throws {
        _ = try await repository(stored: true).saveWorkout(workout)
        let writes = WorkoutRequests.shared.writes(to: "workouts")
        XCTAssertEqual(writes.map(\.method), ["PATCH"])
        XCTAssertEqual(writes.first?.body["name"] as? String, "Push")
        XCTAssertEqual(writes.first.map { Set($0.body.keys) }, ["id", "name"],
                       "neither the program nor the settings")
        XCTAssertEqual(writes.first?.query.contains("id=eq.\(workout.id)"), true, "only this workout")
        let cleared = WorkoutRequests.shared.writes(to: "workout_exercises")
        XCTAssertEqual(cleared.map(\.method), ["DELETE"])
        XCTAssertEqual(cleared.first?.query.contains("workout_id=eq.\(workout.id)"), true, "only its exercises")
    }

    func testANewWorkoutJoinsTheActiveProgram() async throws {
        _ = try await repository(stored: false).saveWorkout(workout)
        let writes = WorkoutRequests.shared.writes(to: "workouts")
        XCTAssertEqual(writes.map(\.method), ["PATCH", "POST"])
        XCTAssertEqual((writes.last?.body["program_id"] as? String).flatMap(UUID.init(uuidString:)), active)
        XCTAssertEqual(writes.last?.body["weekdays"] as? [Int], [2])
        XCTAssertEqual(writes.last?.body["notes"] as? String, "Belt on")
    }

    /// Issue #147: a new account has no program, and a workout can't be stored without one.
    func testTheFirstWorkoutsShareANewProgram() async throws {
        let repo = try repository(stored: false, hasPrograms: false)
        _ = try await repo.saveWorkout(workout)
        _ = try await repo.saveWorkout(Workout(name: "Pull", order: 0, exercises: []))

        let programs = WorkoutRequests.shared.writes(to: "programs")
        XCTAssertEqual(programs.map(\.method), ["POST"], "one program for both")
        let program = try XCTUnwrap(programs.first?.body)
        XCTAssertEqual(program["is_active"] as? Bool, true)
        XCTAssertEqual(program["id"] as? String, program["user_id"] as? String, "the same one on every device")
        XCTAssertEqual(programs.first?.prefer?.contains("resolution=ignore-duplicates"), true)
        let inserted = WorkoutRequests.shared.writes(to: "workouts").filter { $0.method == "POST" }
        XCTAssertEqual(inserted.map { $0.body["name"] as? String }, ["Push", "Pull"])
        XCTAssertEqual(Set(inserted.map { $0.body["program_id"] as? String }), [program["id"] as? String])
    }

    func testTryingAgainAfterAFailedFirstSaveUsesTheSameProgram() async throws {
        let repo = try repository(stored: false, hasPrograms: false)
        WorkoutRequests.shared.refuseNextWorkout()
        do {
            _ = try await repo.saveWorkout(workout)
            XCTFail("expected an error")
        } catch { /* expected */ }
        _ = try await repo.saveWorkout(workout)

        let programs = WorkoutRequests.shared.writes(to: "programs")
        XCTAssertEqual(programs.count, 1)
        let inserted = WorkoutRequests.shared.writes(to: "workouts").filter { $0.method == "POST" }
        XCTAssertEqual(inserted.map { $0.body["program_id"] as? String },
                       Array(repeating: programs.first?.body["id"] as? String, count: 2))
    }

    func testASettingIsSentByItself() async throws {
        try await repository(stored: true).saveSetting(.restSeconds(nil), for: workout.id)
        let writes = WorkoutRequests.shared.writes()
        XCTAssertEqual(writes.map(\.method), ["PATCH"])
        XCTAssertEqual(writes.first.map { Set($0.body.keys) }, ["rest_seconds"])
        XCTAssertEqual(writes.first?.query.contains("id=eq.\(workout.id)"), true, "only this workout")
    }

    func testASettingForADeletedWorkoutFails() async throws {
        let repo = try repository(stored: false)
        do {
            try await repo.saveSetting(.notes("x"), for: workout.id)
            XCTFail("expected an error")
        } catch { /* expected */ }
    }
}

/// The requests a test caused, and the rows the pretend server holds.
private final class WorkoutRequests: @unchecked Sendable {
    struct Request {
        let method: String
        let table: String
        let query: String
        let prefer: String?
        let body: [String: Any]
    }

    static let shared = WorkoutRequests()
    private let lock = NSLock()
    private var requests: [Request] = []
    private var storedWorkout: UUID?
    private var programs: [(id: UUID, isActive: Bool)] = []
    private var refusesWorkout = false

    func refuseNextWorkout() { lock.withLock { refusesWorkout = true } }

    func reset(storedWorkout: UUID? = nil, programs: [(id: UUID, isActive: Bool)] = []) {
        lock.withLock {
            requests = []
            self.storedWorkout = storedWorkout
            self.programs = programs
            refusesWorkout = false
        }
    }

    func writes(to table: String? = nil) -> [Request] {
        lock.withLock { requests.filter { $0.method != "GET" && (table == nil || $0.table == table) } }
    }

    /// Records the request and returns the rows to answer with, or nil to refuse it.
    func answer(_ request: Request) -> String? {
        lock.withLock {
            requests.append(request)
            switch (request.method, request.table) {
            case ("PATCH", "workouts"):
                return storedWorkout.map { "[{\"id\":\"\($0.uuidString)\"}]" } ?? "[]"
            case ("POST", "workouts") where refusesWorkout:
                refusesWorkout = false
                return nil
            case ("GET", "programs"):
                return "[" + programs.map { "{\"id\":\"\($0.id.uuidString)\",\"is_active\":\($0.isActive)}" }
                    .joined(separator: ",") + "]"
            case ("POST", "programs"):
                if let id = (request.body["id"] as? String).flatMap(UUID.init(uuidString:)) {
                    programs.append((id, request.body["is_active"] as? Bool ?? false))
                }
                return "[]"
            default:
                return "[]"
            }
        }
    }
}

private final class WorkoutRequestProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let body = (try? JSONSerialization.jsonObject(with: bodyData())) as? [String: Any] ?? [:]
        let rows = WorkoutRequests.shared.answer(.init(
            method: request.httpMethod ?? "GET", table: url.lastPathComponent,
            query: url.query ?? "", prefer: request.value(forHTTPHeaderField: "Prefer"), body: body))
        let response = HTTPURLResponse(url: url, statusCode: rows == nil ? 400 : 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((rows ?? #"{"message":"refused"}"#).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands a body to a protocol as a stream.
    private func bodyData() -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }
}
