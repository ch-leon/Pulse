import Foundation
import Observation

/// Whether someone is signed in. `AppShell` shows the sign-in screen when nobody is.
@MainActor
@Observable
final class LoginStore {
    enum State { case checking, signedIn, signedOut }

    private(set) var state: State
    private let repo: any LoginRepository
    private var signIns = 0

    init(repo: any LoginRepository) {
        self.repo = repo
        // A stored login opens the app straight away; `check` confirms it afterwards.
        state = repo.hasStoredLogin ? .signedIn : .checking
    }

    /// Call at launch and when the app comes to the front.
    func check() async {
        let before = signIns
        let signedIn = await repo.hasLogin()
        // Signing in while this was checking is newer than its answer.
        guard before == signIns else { return }
        let next: State = signedIn ? .signedIn : .signedOut
        if state != next { state = next }
    }

    func signIn(email: String, password: String) async throws {
        try await repo.signIn(email: email, password: password)
        signIns += 1
        state = .signedIn
    }

    /// Runs for as long as the app is open.
    func watchForSignOuts() async {
        for await _ in repo.signOuts { await check() }
    }
}
