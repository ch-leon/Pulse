import Supabase
import XCTest
@testable import Pulse
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Issue #109: what the live repository counts before a folder is deleted. A count of
/// nothing deletes the folder without asking, so anything less than a full read fails.
@MainActor
final class SupabaseFolderCountTests: XCTestCase {
    private let folder = UUID(), nested = UUID(), program = UUID()

    override func tearDown() async throws { FolderRows.shared.set([:]) }

    private func repository(signedIn: Bool = true) throws -> SupabaseFolderRepository {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FolderRowsProtocol.self]
        let url = try XCTUnwrap(URL(string: "https://folder-test.invalid"))
        let storage: any AuthLocalStorage = signedIn ? try ReplayAuthStorage() : SignedOutStorage()
        return SupabaseFolderRepository(client: SupabaseClient(
            supabaseURL: url, supabaseKey: "test", options: SupabaseClientOptions(
                db: .init(encoder: SupabaseDecoding.encoder, decoder: SupabaseDecoding.decoder),
                auth: .init(storage: storage, storageKey: "replay-session", autoRefreshToken: false),
                global: .init(session: URLSession(configuration: config)))))
    }

    private func row(_ values: [String: UUID?]) -> String {
        "{" + values.map { "\"\($0)\":" + ($1.map { "\"\($0.uuidString)\"" } ?? "null") }.joined(separator: ",") + "}"
    }

    private var folders: [String] {
        [row(["id": folder, "parent_folder_id": nil]), row(["id": nested, "parent_folder_id": folder])]
    }

    func testEveryPageIsCounted() async throws {
        FolderRows.shared.set([
            "folders": folders,
            "programs": [row(["id": program, "folder_id": nested])],
            "workouts": (0..<600).map { row(["program_id": program, "folder_id": $0 < 500 ? nested : nil]) },
        ])
        let count = try await repository().deletionCount(for: folder)
        XCTAssertEqual([count.folders, count.programs, count.workouts, count.workoutsElsewhere], [1, 1, 600, 100])
    }

    func testAnEmptyFolderCountsAsEmpty() async throws {
        FolderRows.shared.set(["folders": [row(["id": folder, "parent_folder_id": nil])]])
        let count = try await repository().deletionCount(for: folder)
        XCTAssertEqual(count.total, 0)
    }

    /// Without a session the server answers "no rows" rather than an error.
    func testCountingWithoutASessionFails() async throws {
        FolderRows.shared.set(["folders": folders])
        await assertFails(try repository(signedIn: false))
    }

    func testAFolderMissingFromTheAnswerFails() async throws {
        await assertFails(try repository())
    }

    private func assertFails(_ repo: SupabaseFolderRepository, line: UInt = #line) async {
        do {
            let count = try await repo.deletionCount(for: folder)
            XCTFail("expected an error, got \(count)", line: line)
        } catch { /* expected */ }
    }
}

private struct SignedOutStorage: AuthLocalStorage {
    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { nil }
    func remove(key: String) throws {}
}

/// The rows the pretend server holds, by table.
private final class FolderRows: @unchecked Sendable {
    static let shared = FolderRows()
    private let lock = NSLock()
    private var tables: [String: [String]] = [:]
    func set(_ tables: [String: [String]]) { lock.withLock { self.tables = tables } }
    func rows(_ table: String) -> [String] { lock.withLock { tables[table] ?? [] } }
}

/// Answers one page at a time, and like the real server only for a signed-in request.
private final class FolderRowsProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else { return }
        func number(_ name: String) -> Int? { items.first { $0.name == name }?.value.flatMap(Int.init) }
        let anonymous = request.value(forHTTPHeaderField: "Authorization") == "Bearer test"
        let rows = anonymous ? [] : FolderRows.shared.rows(url.lastPathComponent)
        let page = rows.dropFirst(number("offset") ?? 0).prefix(number("limit") ?? 1_000)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("[\(page.joined(separator: ","))]".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
