import Supabase
import XCTest
@testable import Pulse

/// Uses the real Supabase client with a pretend login server.
final class AuthGatewayTests: XCTestCase {
    private enum Stored { case none, valid, expired }

    override func setUp() async throws { PretendLoginServer.answer = .accept }

    private func gateway(_ stored: Stored) throws -> AuthGateway {
        let url = try XCTUnwrap(URL(string: "https://gateway-test.invalid"))
        let storage = MemoryLogin(data: stored == .none ? nil
            : try JSONEncoder().encode(PretendLoginServer.session(expired: stored == .expired)))
        return AuthGateway(client: SupabaseClient(supabaseURL: url, supabaseKey: "public-key", options: .init(
            auth: .init(storage: storage, storageKey: "login", autoRefreshToken: false),
            global: .init(session: SupabaseClientProvider.network(standIns: [PretendLoginServer.self])))))
    }

    func testNoStoredLoginNeedsSignIn() async throws {
        let gateway = try gateway(.none)
        XCTAssertFalse(gateway.hasStoredLogin)
        let hasLogin = await gateway.hasLogin()
        XCTAssertFalse(hasLogin)
    }

    func testAnExpiredLoginIsRefreshed() async throws {
        let hasLogin = try await gateway(.expired).hasLogin()
        XCTAssertTrue(hasLogin)
    }

    /// The case that used to need Xcode.
    func testALoginTheServerRefusesNeedsSignIn() async throws {
        for code in ["refresh_token_not_found", "refresh_token_already_used", "session_not_found", "session_expired"] {
            PretendLoginServer.answer = .refuse(400, code)
            let hasLogin = try await gateway(.expired).hasLogin()
            XCTAssertFalse(hasLogin, code)
        }
    }

    func testNoConnectionKeepsTheStoredLogin() async throws {
        PretendLoginServer.answer = .offline
        let hasLogin = try await gateway(.expired).hasLogin()
        XCTAssertTrue(hasLogin)
    }

    func testServerTroubleKeepsTheStoredLogin() async throws {
        for (status, code) in [(500, "unexpected_failure"), (429, "over_request_rate_limit")] {
            PretendLoginServer.answer = .refuse(status, code)
            let hasLogin = try await gateway(.expired).hasLogin()
            XCTAssertTrue(hasLogin, code)
        }
    }

    func testSigningInReplacesARefusedLogin() async throws {
        let gateway = try gateway(.expired)
        PretendLoginServer.answer = .refuse(400, "refresh_token_not_found")
        let before = await gateway.hasLogin()
        XCTAssertFalse(before)
        PretendLoginServer.answer = .accept
        try await gateway.signIn(email: "a@example.com", password: "right")
        let after = await gateway.hasLogin()
        XCTAssertTrue(after)
    }

    func testSignInFailuresAreTranslated() async throws {
        let cases: [(PretendLoginServer.Answer, LoginError)] = [
            (.refuse(400, "invalid_credentials"), .wrongDetails),
            (.refuse(429, "over_request_rate_limit"), .tooManyTries),
            (.refuse(500, "unexpected_failure"), .unavailable),
            (.offline, .noConnection)]
        for (answer, expected) in cases {
            PretendLoginServer.answer = answer
            let gateway = try gateway(.none)
            do {
                try await gateway.signIn(email: "a@example.com", password: "x")
                XCTFail("expected \(expected)")
            } catch { XCTAssertEqual(error as? LoginError, expected) }
        }
    }
}

private final class MemoryLogin: AuthLocalStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    init(data: Data?) { self.data = data }
    func store(key: String, value: Data) throws { if key == "login" { lock.withLock { data = value } } }
    func retrieve(key: String) throws -> Data? { key == "login" ? lock.withLock { data } : nil }
    func remove(key: String) throws { if key == "login" { lock.withLock { data = nil } } }
}

private final class PretendLoginServer: URLProtocol {
    enum Answer { case accept, offline, refuse(Int, String) }
    nonisolated(unsafe) static var answer = Answer.accept

    static func session(expired: Bool) -> Session {
        let user = Supabase.User(id: UUID(), appMetadata: [:], userMetadata: [:], aud: "authenticated",
                                 createdAt: .now, updatedAt: .now)
        return Session(accessToken: "token", tokenType: "bearer", expiresIn: 3600,
                       expiresAt: Date.now.timeIntervalSince1970 + (expired ? -60 : 3600),
                       refreshToken: "refresh", user: user)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        var status = 200, body = Data()
        switch Self.answer {
        case .accept:
            body = (try? AuthClient.Configuration.jsonEncoder.encode(Self.session(expired: false))) ?? Data()
        case .offline:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        case .refuse(let code, let name):
            status = code
            body = Data(#"{"code":"\#(name)","message":"refused"}"#.utf8)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json",
                                                            // Says that `code` is the error's name.
                                                            "X-Supabase-Api-Version": "2024-01-01"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
