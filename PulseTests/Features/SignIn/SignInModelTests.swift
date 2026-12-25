import XCTest
@testable import Pulse

@MainActor
final class SignInModelTests: XCTestCase {
    func testAStoredLoginOpensTheAppBeforeTheCheckFinishes() {
        XCTAssertEqual(LoginStore(repo: FakeLogin(stored: true)).state, .signedIn)
        XCTAssertEqual(LoginStore(repo: FakeLogin(stored: false)).state, .checking)
    }

    func testARefusedLoginAsksForSignIn() async {
        let store = LoginStore(repo: FakeLogin(stored: true, accepted: false))
        await store.check()
        XCTAssertEqual(store.state, .signedOut)
    }

    func testLosingTheLoginWhileOpenAsksForSignIn() async {
        let repo = FakeLogin(stored: true)
        let store = LoginStore(repo: repo)
        await store.check()
        XCTAssertEqual(store.state, .signedIn)
        repo.accepted = false
        repo.endSignOuts(after: 1)
        await store.watchForSignOuts()
        XCTAssertEqual(store.state, .signedOut)
    }

    func testAnOldCheckDoesNotUndoASignIn() async throws {
        let repo = FakeLogin(stored: false, accepted: false)
        let store = LoginStore(repo: repo)
        repo.duringCheck = { try? await store.signIn(email: "a@example.com", password: "right") }
        await store.check()
        XCTAssertEqual(store.state, .signedIn)
    }

    func testSigningInTrimsTheEmailAndClearsThePassword() async {
        let repo = FakeLogin(stored: false, accepted: false)
        let store = LoginStore(repo: repo)
        await store.check()
        let model = SignInModel(login: store)
        model.email = " a@example.com \n"
        model.password = " right "
        await model.submit()
        XCTAssertEqual(repo.tries.map(\.email), ["a@example.com"])
        XCTAssertEqual(repo.tries.map(\.password), [" right "], "spaces can be part of a password")
        XCTAssertEqual(store.state, .signedIn)
        XCTAssertEqual(model.password, "")
        XCTAssertNil(model.errorMessage)
    }

    func testAFailedTryKeepsWhatWasTypedAndSaysWhy() async {
        let repo = FakeLogin(stored: false, accepted: false)
        repo.failure = .wrongDetails
        let store = LoginStore(repo: repo)
        await store.check()
        let model = SignInModel(login: store)
        (model.email, model.password) = ("a@example.com", "wrong")
        await model.submit()
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertEqual(model.errorMessage, SignInModel.message(for: LoginError.wrongDetails))
        XCTAssertEqual([model.email, model.password], ["a@example.com", "wrong"])
        XCTAssertTrue(model.canSubmit)
        repo.failure = nil
        await model.submit()
        XCTAssertEqual(store.state, .signedIn)
        XCTAssertNil(model.errorMessage)
    }

    func testBlankDetailsAreNotSent() async {
        let repo = FakeLogin(stored: false)
        let model = SignInModel(login: LoginStore(repo: repo))
        for (email, password) in [("", "x"), ("  ", "x"), ("a@example.com", "")] {
            (model.email, model.password) = (email, password)
            XCTAssertFalse(model.canSubmit)
            await model.submit()
        }
        XCTAssertTrue(repo.tries.isEmpty)
    }

    func testASecondTapWhileSigningInIsIgnored() async {
        let repo = FakeLogin(stored: false)
        let model = SignInModel(login: LoginStore(repo: repo))
        (model.email, model.password) = ("a@example.com", "right")
        repo.duringSignIn = {
            XCTAssertTrue(model.isSubmitting)
            await model.submit()
        }
        await model.submit()
        XCTAssertEqual(repo.tries.count, 1)
        XCTAssertFalse(model.isSubmitting)
    }

    func testEachFailureHasItsOwnMessage() {
        let errors: [LoginError] = [.wrongDetails, .tooManyTries, .noConnection, .unavailable]
        XCTAssertEqual(Set(errors.map { SignInModel.message(for: $0) }).count, errors.count)
    }
}

@MainActor
private final class FakeLogin: LoginRepository {
    nonisolated let hasStoredLogin: Bool
    nonisolated let signOuts: AsyncStream<Void>
    private nonisolated let continuation: AsyncStream<Void>.Continuation
    var accepted: Bool
    var failure: LoginError?
    var tries: [(email: String, password: String)] = []
    var duringCheck: (() async -> Void)?
    var duringSignIn: (() async -> Void)?

    init(stored: Bool, accepted: Bool = true) {
        hasStoredLogin = stored
        self.accepted = accepted
        (signOuts, continuation) = AsyncStream.makeStream(of: Void.self)
    }

    func endSignOuts(after count: Int) {
        for _ in 0..<count { continuation.yield() }
        continuation.finish()
    }

    func hasLogin() async -> Bool {
        let answer = accepted
        await duringCheck?()
        return answer
    }

    func signIn(email: String, password: String) async throws {
        tries.append((email, password))
        await duringSignIn?()
        if let failure { throw failure }
        accepted = true
    }
}
