import Foundation
import Supabase

#if DEBUG
/// DEBUG-only dev credentials sourced from the launch environment (never the
/// bundle — BAK-203: anything in Info.plist ships in plaintext in every build).
/// Set DEV_USER_EMAIL / DEV_USER_PASSWORD on the Pulse scheme's Run action
/// (Edit Scheme… → Run → Arguments → Environment Variables) to auto-sign-in
/// during development.
struct DevCredentials {
    let email: String
    let password: String

    init?(environment: [String: String]) {
        guard let email = environment["DEV_USER_EMAIL"], !email.isEmpty,
              let password = environment["DEV_USER_PASSWORD"], !password.isEmpty
        else { return nil }
        self.email = email
        self.password = password
    }
}
#endif

/// The Supabase login. DEBUG builds can also sign in the dev user from launch-
/// environment credentials when there is no usable login.
actor AuthGateway: LoginRepository {
    private let client: SupabaseClient

    init(client: SupabaseClient) {
        self.client = client
    }

    nonisolated var hasStoredLogin: Bool { client.auth.currentSession != nil }

    nonisolated var signOuts: AsyncStream<Void> {
        let changes = client.auth.authStateChanges
        return AsyncStream { continuation in
            let task = Task {
                for await change in changes where change.event == .signedOut { continuation.yield() }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func hasLogin() async -> Bool {
        do {
            _ = try await client.auth.session   // refreshes a login that has run out
            return true
        } catch {
            // The client can keep a login that the server refuses, so having one isn't enough.
            guard Self.needsSignIn(error) || !hasStoredLogin else { return true }
        }
        #if DEBUG
        if let dev = DevCredentials(environment: ProcessInfo.processInfo.environment) {
            do {
                try await signIn(email: dev.email, password: dev.password)
                return true
            } catch { print("[Supabase] dev sign-in failed: \(error)") }
        }
        #endif
        return false
    }

    func signIn(email: String, password: String) async throws {
        do {
            _ = try await client.auth.signIn(email: email, password: password)
        } catch {
            print("[Supabase] sign-in failed: \(error)")
            throw Self.loginError(for: error)
        }
    }

    /// True when only signing in again can help. Anything else, such as no connection or
    /// server trouble, can pass.
    static func needsSignIn(_ error: Error) -> Bool {
        guard let error = error as? AuthError else { return false }
        return endedLoginCodes.contains(error.errorCode.rawValue)
    }

    /// https://supabase.com/docs/guides/auth/debugging/error-codes
    private static let endedLoginCodes: Set = [
        "session_not_found", "session_expired", "refresh_token_not_found",
        "refresh_token_already_used", "user_not_found", "user_banned"]

    static func loginError(for error: Error) -> LoginError {
        if error is URLError { return .noConnection }
        switch (error as? AuthError)?.errorCode.rawValue {
        case "invalid_credentials": return .wrongDetails
        case "over_request_rate_limit": return .tooManyTries
        default: return .unavailable
        }
    }
}
