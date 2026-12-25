import Foundation

/// Pretend login for UI tests and previews. Accepts one email and password.
actor InMemoryLoginRepository: LoginRepository {
    static let email = "alex@example.com"
    static let password = "correct-password"

    nonisolated let hasStoredLogin: Bool
    nonisolated let signOuts = AsyncStream<Void> { $0.finish() }
    private var signedIn: Bool

    init(signedIn: Bool = true) {
        hasStoredLogin = signedIn
        self.signedIn = signedIn
    }

    func hasLogin() async -> Bool { signedIn }

    func signIn(email: String, password: String) async throws {
        guard email == Self.email, password == Self.password else { throw LoginError.wrongDetails }
        signedIn = true
    }
}
