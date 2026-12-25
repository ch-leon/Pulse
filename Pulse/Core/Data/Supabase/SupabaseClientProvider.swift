import Foundation
import Supabase

/// Builds the shared Supabase client from `AppConfig`. Create once at launch and
/// share the instance across all repositories.
enum SupabaseClientProvider {
    static func make(_ config: AppConfig) -> SupabaseClient {
        SupabaseClient(
            supabaseURL: config.supabaseURL,
            supabaseKey: config.anonKey,
            options: SupabaseClientOptions(
                db: SupabaseClientOptions.DatabaseOptions(
                    encoder: SupabaseDecoding.encoder,
                    decoder: SupabaseDecoding.decoder),
                global: SupabaseClientOptions.GlobalOptions(session: network())))
    }

    /// `standIns` answer in place of the server in tests.
    static func network(standIns: [AnyClass] = []) -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.protocolClasses = [AnonymousRequestBlocker.self] + standIns + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }
}

/// Fails any database request that has no login (#140).
///
/// When the login can't be refreshed, the Supabase client sends the request anyway, as
/// nobody. The server then answers "no rows" without an error, so a full account looks
/// empty and a delete looks done. Failing instead lets the client try a read again, which
/// refreshes the login first. Signing in uses other addresses and isn't affected.
final class AnonymousRequestBlocker: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        guard request.url?.path.contains("/rest/v1/") == true else { return false }
        // Without a login, the client sends the app's public key in its place.
        guard let login = request.value(forHTTPHeaderField: "Authorization") else { return true }
        return login == request.value(forHTTPHeaderField: "apikey").map { "Bearer \($0)" }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // Some screens show this text. Being offline is the usual cause.
        client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired, userInfo: [
            NSLocalizedDescriptionKey: "Pulse couldn't confirm your login. Check your connection and try again."]))
    }

    override func stopLoading() {}
}
