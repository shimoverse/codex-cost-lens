import AppKit
import AuthenticationServices
import CryptoKit
import Security

// Only the app's Firebase session is persisted, in the current Mac user's login
// Keychain. It is never shared through preferences, iCloud or the pairing store.
protocol CloudCredentials {
    func read(project: String) throws -> Data?
    func write(_ value: Data?, project: String) throws
}

private struct LoginKeychain: CloudCredentials {
    private func item(_ project: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "local.costlens.CodexMeter.google.v1", kSecAttrAccount: project]
    }

    func read(project: String) throws -> Data? {
        var query = item(project)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw CloudAuth.Failure.keychain }
        return data
    }

    func write(_ value: Data?, project: String) throws {
        var query = item(project)
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw CloudAuth.Failure.keychain }
            return
        }
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: value] as CFDictionary)
        if status == errSecItemNotFound {
            query[kSecValueData] = value
            status = SecItemAdd(query as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CloudAuth.Failure.keychain }
    }
}

// Never forward a code, verifier or token to a redirect target.
private final class AuthTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 35
        let client = URLSession(configuration: config)
        defer { client.invalidateAndCancel() }
        let (data, response) = try await client.data(for: request, delegate: AuthTransport())
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

@MainActor private final class LoginWindow: NSObject, ASWebAuthenticationPresentationContextProviding {
    let window: NSWindow
    private var browser: ASWebAuthenticationSession?
    private var waiting: CheckedContinuation<URL, Error>?

    init(_ window: NSWindow) { self.window = window }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }

    func open(_ url: URL, scheme: String) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                let browser = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { [weak self] url, error in
                    Task { @MainActor in
                        if let url, error == nil { self?.finish(.success(url)) }
                        else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                            self?.finish(.failure(CloudAuth.Failure.cancelled))
                        } else { self?.finish(.failure(CloudAuth.Failure.unavailable)) }
                    }
                }
                browser.presentationContextProvider = self
                self.browser = browser
                if !browser.start() { finish(.failure(CloudAuth.Failure.unavailable)) }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    func cancel() {
        browser?.cancel()
        finish(.failure(CloudAuth.Failure.cancelled))
    }

    private func finish(_ result: Result<URL, Error>) {
        browser = nil
        waiting?.resume(with: result)
        waiting = nil
    }
}

@MainActor final class CloudAuth {
    enum Failure: Error { case unconfigured, cancelled, invalidResponse, expired, unavailable, keychain }

    struct Session: Codable {
        let uid, email, idToken: String
        fileprivate let refreshToken, project: String
        fileprivate let expires: Date
    }

    struct Configuration {
        let project, client, scheme, key, bundleID: String

        init?(plist: [String: Any], bundleID: String?, schemes: [String]) {
            guard let bundleID, bundleID == plist["BUNDLE_ID"] as? String,
                  let project = plist["PROJECT_ID"] as? String,
                  project.range(of: #"^[a-z][a-z0-9-]{4,28}[a-z0-9]$"#, options: .regularExpression) != nil,
                  let appID = plist["GOOGLE_APP_ID"] as? String, !appID.isEmpty,
                  let client = plist["CLIENT_ID"] as? String,
                  client.range(of: #"^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil,
                  let scheme = plist["REVERSED_CLIENT_ID"] as? String,
                  scheme == client.split(separator: ".").reversed().joined(separator: "."), schemes.contains(scheme),
                  let key = plist["API_KEY"] as? String,
                  key.range(of: #"^[A-Za-z0-9_-]{20,128}$"#, options: .regularExpression) != nil
            else { return nil }
            self.project = project
            self.client = client
            self.scheme = scheme
            self.key = key
            self.bundleID = bundleID
        }

        static func load() -> Self? {
            guard let file = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"),
                  let data = try? Data(contentsOf: file),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let types = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]]
            else { return nil }
            return Self(plist: plist, bundleID: Bundle.main.bundleIdentifier,
                        schemes: types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] })
        }
    }

    typealias Send = (URLRequest) async throws -> (Data, Int)
    private let config: Configuration?
    private let credentials: CloudCredentials
    private let send: Send
    private var browser: LoginWindow?
    private var generation = UUID()
    var projectID: String? { config?.project }

    convenience init() { self.init(config: Configuration.load(), credentials: LoginKeychain(), send: AuthTransport.send) }

    init(config: Configuration?, credentials: CloudCredentials, send: @escaping Send) {
        self.config = config
        self.credentials = credentials
        self.send = send
    }

    func restore() throws -> Session? {
        guard let projectID else { throw Failure.unconfigured }
        guard let bytes = try credentials.read(project: projectID) else { return nil }
        guard let session = try? JSONDecoder().decode(Session.self, from: bytes),
              session.project == projectID, !session.refreshToken.isEmpty, !session.uid.isEmpty
        else { throw Failure.keychain }
        return session
    }

    // The coordinator commits credentials only after checking the workspace and migration state.
    func save(_ session: Session) throws {
        guard session.project == projectID else { throw Failure.unconfigured }
        try credentials.write(JSONEncoder().encode(session), project: session.project)
    }

    func cancel() {
        generation = UUID()
        browser?.cancel()
        browser = nil
    }

    func signOut() throws {
        cancel()
        guard let projectID else { throw Failure.unconfigured }
        try credentials.write(nil, project: projectID)
    }

    private func check(_ attempt: UUID) throws {
        guard attempt == generation, !Task.isCancelled else { throw Failure.cancelled }
    }

    func signIn(window: NSWindow) async throws -> Session {
        let presentation = LoginWindow(window)
        defer { if browser === presentation { browser = nil } }
        return try await authorize { url, scheme in
            self.browser = presentation
            return try await presentation.open(url, scheme: scheme)
        }
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw Failure.unavailable }
        return base64URL(Data(bytes))
    }

    private static func form(_ fields: [String: String]) -> String {
        let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return fields.sorted { $0.key < $1.key }.map {
            $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")
        }.joined(separator: "&")
    }

    // Apple platform OAuth client, authorization code flow with S256 PKCE.
    // https://developers.google.com/identity/protocols/oauth2/native-app
    func authorize(open: (URL, String) async throws -> URL) async throws -> Session {
        guard let config else { throw Failure.unconfigured }
        cancel()
        let attempt = generation
        try check(attempt)
        let verifier = try Self.random(), state = try Self.random(), nonce = try Self.random()
        let redirect = config.scheme + ":/oauth2callback"
        let fields = ["client_id": config.client, "redirect_uri": redirect, "response_type": "code",
                      "scope": "openid email", "state": state, "nonce": nonce, "prompt": "select_account",
                      "code_challenge_method": "S256",
                      "code_challenge": Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))]
        guard let url = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?" + Self.form(fields)) else {
            throw Failure.unconfigured
        }
        let callback = try await open(url, config.scheme)
        try check(attempt)
        guard let reply = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              reply.scheme == config.scheme, reply.host == nil, reply.percentEncodedPath == "/oauth2callback",
              reply.fragment == nil, let items = reply.queryItems,
              items.filter({ $0.name == "state" }).map(\.value) == [state] else { throw Failure.invalidResponse }
        if let error = items.first(where: { $0.name == "error" }) {
            throw error.value == "access_denied" ? Failure.cancelled : Failure.invalidResponse
        }
        let codes = items.filter { $0.name == "code" }
        guard codes.count == 1, let code = codes[0].value, !code.isEmpty else { throw Failure.invalidResponse }
        let body = Self.form(["client_id": config.client, "code": code, "code_verifier": verifier,
                              "redirect_uri": redirect, "grant_type": "authorization_code"])
        let google = try await post("https://oauth2.googleapis.com/token", body: Data(body.utf8), attempt: attempt)
        guard let token = google["id_token"] as? String else { throw Failure.invalidResponse }

        // This only binds the response to this browser request. Firebase verifies
        // the Google token and issues the actual identity used by Firestore.
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { throw Failure.invalidResponse }
        let encoded = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let payload = Data(base64Encoded: encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4)),
              let claims = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              claims["nonce"] as? String == nonce, claims["aud"] as? String == config.client
        else { throw Failure.invalidResponse }
        let payloadBody: [String: Any] = [
            "requestUri": "https://\(config.project).firebaseapp.com", "returnSecureToken": true,
            "postBody": Self.form(["providerId": "google.com", "id_token": token])
        ]
        let data = try JSONSerialization.data(withJSONObject: payloadBody)
        let result = try await post("https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=" + config.key,
                                    body: data, json: true, attempt: attempt)
        guard result["providerId"] as? String == "google.com",
              let uid = result["localId"] as? String, !uid.isEmpty,
              let email = result["email"] as? String, !email.isEmpty else { throw Failure.invalidResponse }
        return try session(result, uid: uid, email: email, refresh: false)
    }

    // https://firebase.google.com/docs/reference/rest/auth
    func refreshed(_ current: Session) async throws -> Session {
        guard let config, current.project == config.project else { throw Failure.unconfigured }
        let attempt = generation
        try check(attempt)
        if current.expires.timeIntervalSinceNow > 120 { return current }
        let body = Self.form(["grant_type": "refresh_token", "refresh_token": current.refreshToken])
        let reply = try await post("https://securetoken.googleapis.com/v1/token?key=" + config.key,
                                   body: Data(body.utf8), attempt: attempt)
        guard reply["user_id"] as? String == current.uid else { throw Failure.expired }
        return try session(reply, uid: current.uid, email: current.email, refresh: true)
    }

    private func session(_ reply: [String: Any], uid: String, email: String, refresh: Bool) throws -> Session {
        guard let projectID, let token = reply[refresh ? "id_token" : "idToken"] as? String, !token.isEmpty,
              let key = reply[refresh ? "refresh_token" : "refreshToken"] as? String, !key.isEmpty,
              let text = reply[refresh ? "expires_in" : "expiresIn"] as? String,
              let lifetime = Int(text), (1...86400).contains(lifetime)
        else { throw Failure.invalidResponse }
        return Session(uid: uid, email: email, idToken: token, refreshToken: key, project: projectID,
                       expires: Date().addingTimeInterval(Double(lifetime)))
    }

    private func post(_ path: String, body: Data, json: Bool = false, attempt: UUID) async throws -> [String: Any] {
        try check(attempt)
        guard let config, let url = URL(string: path) else { throw Failure.unconfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(json ? "application/json" : "application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(config.bundleID, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        let data: Data, status: Int
        do { (data, status) = try await send(request) }
        catch {
            try check(attempt)
            throw Failure.unavailable
        }
        try check(attempt)
        guard status == 200 else {
            if url.host == "securetoken.googleapis.com", status == 400 || status == 401 {
                throw Failure.expired
            }
            throw status == 400 ? Failure.invalidResponse : Failure.unavailable
        }
        guard data.count <= 256 * 1024, let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw Failure.invalidResponse }
        return result
    }
}

#if CLOUD_TEST
extension CloudAuth.Session {
    init(uid: String, email: String, idToken: String) {
        self.init(uid: uid, email: email, idToken: idToken, refreshToken: "fixture", project: "demo-cost-lens",
                  expires: Date().addingTimeInterval(3600))
    }
}
#endif
