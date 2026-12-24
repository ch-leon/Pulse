import Supabase
import XCTest
@testable import Pulse

/// Issue #140: when the login can't be refreshed, a request fails instead of being
/// answered as if the account were empty. Uses the real client with a pretend server.
final class AnonymousRequestTests: XCTestCase {
    override func setUp() async throws { LoginServer.reset() }

    private func client(expired: Bool) throws -> SupabaseClient {
        let url = try XCTUnwrap(URL(string: "https://login-test.invalid"))
        return SupabaseClient(supabaseURL: url, supabaseKey: "public-key", options: SupabaseClientOptions(
            db: .init(encoder: SupabaseDecoding.encoder, decoder: SupabaseDecoding.decoder),
            auth: .init(storage: try StoredLogin(expired: expired), storageKey: "login", autoRefreshToken: false),
            global: .init(session: SupabaseClientProvider.network(standIns: [LoginServer.self]))))
    }

    func testAReadRefreshesTheLoginAndTriesAgain() async throws {
        LoginServer.failedRefreshes = 1
        let workouts = try await SupabaseWorkoutRepository(client: client(expired: true)).fetchWorkouts()
        XCTAssertEqual(workouts, [], "the answer for the signed-in account")
        XCTAssertEqual(LoginServer.logins, ["Bearer fresh"], "nothing reached the server without a login")
    }

    /// Opening the app in a gym without signal, over an hour after the last time.
    @MainActor
    func testTheOfflineCopyIsShownAndKeptWhenTheLoginCantBeRefreshed() async throws {
        let account = UUID()
        let cache = OfflineReadCache(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString), account: { account })
        let saved = [SampleData.pushWorkout]
        cache.save(saved, key: CachedWorkoutRepository.Keys.list)
        LoginServer.failedRefreshes = .max
        let status = OfflineReadStatus()
        let repository = CachedWorkoutRepository(
            wrapping: SupabaseWorkoutRepository(client: try client(expired: true)), cache: cache, status: status)
        let shown = try await repository.fetchWorkouts()
        XCTAssertEqual(shown.map(\.id), saved.map(\.id))
        XCTAssertEqual(LoginServer.logins, [])
    }

    func testADeleteWithoutALoginFails() async throws {
        LoginServer.failedRefreshes = .max
        do {
            try await SupabaseWorkoutRepository(client: client(expired: true)).deleteWorkout(id: UUID())
            XCTFail("nothing was deleted")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .userAuthenticationRequired)
        }
        XCTAssertEqual(LoginServer.logins, [])
    }

    func testAValidLoginIsSentAsBefore() async throws {
        try await SupabaseWorkoutRepository(client: client(expired: false)).deleteWorkout(id: UUID())
        XCTAssertEqual(LoginServer.logins, ["Bearer stored"])
    }

    func testSigningInWorksWithoutALogin() async throws {
        let client = try client(expired: true)
        let session = try await client.auth.signIn(email: "a@example.com", password: "secret")
        XCTAssertEqual(session.accessToken, "fresh")
    }

    func testOnlyDataRequestsAreStopped() throws {
        func stopped(_ path: String, _ headers: [String: String]) throws -> Bool {
            var request = URLRequest(url: try XCTUnwrap(URL(string: "https://login-test.invalid" + path)))
            headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
            return AnonymousRequestBlocker.canInit(with: request)
        }
        let key = ["apikey": "public-key"]
        XCTAssertTrue(try stopped("/rest/v1/workouts", key))
        XCTAssertTrue(try stopped("/rest/v1/rpc/prefer_machine", key.merging(["Authorization": "Bearer public-key"]) { $1 }))
        XCTAssertFalse(try stopped("/rest/v1/workouts", key.merging(["Authorization": "Bearer login"]) { $1 }))
        XCTAssertFalse(try stopped("/auth/v1/token", key))
    }

    func testTheAppsOwnClientHasTheCheck() async {
        do {
            try await SupabaseWorkoutRepository(client: SupabaseClientProvider.make(.placeholder)).deleteWorkout(id: UUID())
            XCTFail("nobody is signed in")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .userAuthenticationRequired)
            XCTAssertTrue(error.localizedDescription.contains("Check your connection"), error.localizedDescription)
        }
    }
}

/// A login kept on the phone. Refreshed ones are stored like the real thing.
private final class StoredLogin: AuthLocalStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?

    init(expired: Bool) throws {
        data = try JSONEncoder().encode(LoginServer.session(token: "stored", expired: expired))
    }

    func store(key: String, value: Data) throws { if key == "login" { lock.withLock { data = value } } }
    func retrieve(key: String) throws -> Data? { key == "login" ? lock.withLock { data } : nil }
    func remove(key: String) throws { if key == "login" { lock.withLock { data = nil } } }
}

/// Refreshes logins, or fails to, and answers "no rows" to everything else.
private final class LoginServer: URLProtocol {
    nonisolated(unsafe) static var failedRefreshes = 0
    nonisolated(unsafe) static var logins: [String?] = []

    static func reset() { (failedRefreshes, logins) = (0, []) }

    static func session(token: String, expired: Bool) -> Session {
        let user = Supabase.User(id: UUID(), appMetadata: [:], userMetadata: [:], aud: "authenticated",
                                 createdAt: .now, updatedAt: .now)
        return Session(accessToken: token, tokenType: "bearer", expiresIn: 3600,
                       expiresAt: Date.now.timeIntervalSince1970 + (expired ? -60 : 3600),
                       refreshToken: "refresh", user: user)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        var status = 200, body = Data("[]".utf8)
        if url.path.hasPrefix("/auth/v1/token") {
            if url.query?.contains("refresh_token") == true, Self.failedRefreshes > 0 {
                Self.failedRefreshes -= 1
                (status, body) = (400, Data(#"{"code":400,"error_code":"unexpected_failure","msg":"try again"}"#.utf8))
            } else if let fresh = try? AuthClient.Configuration.jsonEncoder.encode(Self.session(token: "fresh", expired: false)) {
                body = fresh
            }
        } else {
            Self.logins.append(request.value(forHTTPHeaderField: "Authorization"))
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
