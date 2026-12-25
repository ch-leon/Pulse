import Foundation
import Observation

@MainActor
@Observable
final class SignInModel {
    var email = ""
    var password = ""
    private(set) var isSubmitting = false
    private(set) var errorMessage: String?
    private let login: LoginStore

    init(login: LoginStore) { self.login = login }

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Only catches blanks. The server decides whether the details are right.
    var canSubmit: Bool { !isSubmitting && !trimmedEmail.isEmpty && !password.isEmpty }

    func submit() async {
        guard canSubmit else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            try await login.signIn(email: trimmedEmail, password: password)
            password = ""
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    static func message(for error: Error) -> String {
        switch error as? LoginError {
        case .wrongDetails: "That email and password don't match. Check both and try again."
        case .tooManyTries: "Too many tries. Wait a few minutes, then try again."
        case .noConnection: "Pulse couldn't connect. Check your connection and try again."
        case .unavailable, nil: "Pulse couldn't sign you in. Try again in a few minutes."
        }
    }
}
