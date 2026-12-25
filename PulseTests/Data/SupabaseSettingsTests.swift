import Supabase
import XCTest
@testable import Pulse
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
final class SupabaseSettingsTests: XCTestCase {
    /// Without a session the server answers "no rows", which must not pass for
    /// "never changed a setting" and replace the copy kept on the phone.
    func testReadingWithoutASessionFails() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NoRows.self]
        let url = try XCTUnwrap(URL(string: "https://settings-test.invalid"))
        let client = SupabaseClient(supabaseURL: url, supabaseKey: "test", options: SupabaseClientOptions(
            auth: .init(storage: SignedOut(), autoRefreshToken: false),
            global: .init(session: URLSession(configuration: config))))
        do {
            let settings = try await SupabaseSettingsRepository(client: client).load()
            XCTFail("expected an error, got \(settings)")
        } catch { /* expected */ }
    }
}

private struct SignedOut: AuthLocalStorage {
    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { nil }
    func remove(key: String) throws {}
}

/// Answers every request with an empty list.
private final class NoRows: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("[]".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
