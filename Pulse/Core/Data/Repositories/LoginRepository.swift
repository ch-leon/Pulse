import Foundation

/// Signs in to an account that already exists. It can't create one: a second account
/// would look like lost training history.
protocol LoginRepository: Sendable {
    /// Whether this phone holds a login, without checking that the server still accepts it.
    var hasStoredLogin: Bool { get }
    /// Fires when the login is removed from the phone while the app is running.
    var signOuts: AsyncStream<Void> { get }
    /// False only when there is no login or the server refused it. Without a connection
    /// a stored login still counts, so Pulse keeps opening in a gym with no signal.
    func hasLogin() async -> Bool
    /// Throws `LoginError`.
    func signIn(email: String, password: String) async throws
}

enum LoginError: Error, Equatable {
    case wrongDetails
    case tooManyTries
    case noConnection
    case unavailable
}
