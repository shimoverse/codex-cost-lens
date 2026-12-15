import Foundation
import CryptoKit

// No real browser, network, Keychain or user data.
private final class MemoryCredentials: CloudCredentials {
    var records: [String: Data] = [:]
    var locked = false

    func read(project: String) throws -> Data? {
        if locked { throw CloudAuth.Failure.keychain }
        return records[project]
    }

    func write(_ value: Data?, project: String) throws {
        if locked { throw CloudAuth.Failure.keychain }
        records[project] = value
    }
}

@MainActor func cloudAuthTests() async throws {
    let project = "demo-cost-lens"
    let bundle = "local.costlens.CodexMeter"
    let client = "12345-fixture.apps.googleusercontent.com"
    let scheme = "com.googleusercontent.apps.12345-fixture"
    let plist = ["PROJECT_ID": project, "CLIENT_ID": client, "REVERSED_CLIENT_ID": scheme,
                 "GOOGLE_APP_ID": "1:12345:ios:example", "BUNDLE_ID": bundle, "API_KEY": String(repeating: "x", count: 32)]
    let config = CloudAuth.Configuration(plist: plist, bundleID: bundle, schemes: [scheme])!
    precondition(CloudAuth.Configuration(plist: plist, bundleID: bundle, schemes: ["another"]) == nil)
    precondition(CloudAuth.Configuration(plist: plist, bundleID: "another", schemes: [scheme]) == nil)
    for field in plist.keys {
        var missing = plist
        missing[field] = nil
        precondition(CloudAuth.Configuration(plist: missing, bundleID: bundle, schemes: [scheme]) == nil)
    }
    func expect(_ result: CloudAuth.Failure, _ operation: () async throws -> Void) async throws {
        do {
            try await operation()
            preconditionFailure("Accepted invalid authorization")
        } catch let error as CloudAuth.Failure { precondition(error == result) }
    }
    func fields(_ data: Data) -> [String: String] {
        let form = "https://example.invalid/?" + String(decoding: data, as: UTF8.self)
        return Dictionary(uniqueKeysWithValues: URLComponents(string: form)!.queryItems!.map { ($0.name, $0.value!) })
    }
    func encoded(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    let credentials = MemoryCredentials()
    let missing = CloudAuth(config: nil, credentials: credentials) { _ in preconditionFailure() }
    try await expect(.unconfigured) { _ = try await missing.authorize { _, _ in preconditionFailure() } }

    var requests: [String] = []
    var callback = "", user = "synthetic-owner", refreshStatus = 200
    var requestFields = [String: String]()
    var staleNonce = false
    var onResponse: (() throws -> Void)?
    let send: CloudAuth.Send = { request in
        precondition(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == bundle)
        precondition(request.httpMethod == "POST" && request.url?.scheme == "https")
        let host = request.url!.host!
        requests.append(host)
        let body = request.httpBody!
        var response = [String: String]()
        switch host {
        case "oauth2.googleapis.com":
            let form = fields(body)
            let verifier = form["code_verifier"]!
            let challenge = encoded(Data(SHA256.hash(data: Data(verifier.utf8))))
            precondition(verifier.count >= 43 && challenge == requestFields["code_challenge"])
            precondition(form["redirect_uri"] == callback && form["client_id"] == client)
            precondition(form["code"] == "one+time/code" && form["client_secret"] == nil)
            let claims = ["nonce": staleNonce ? "expired" : requestFields["nonce"]!, "aud": client]
            let payload = encoded(try JSONSerialization.data(withJSONObject: claims))
            response = ["id_token": "header." + payload + ".synthetic"]
        case "identitytoolkit.googleapis.com":
            precondition(request.url?.path == "/v1/accounts:signInWithIdp")
            let data = try JSONSerialization.jsonObject(with: body) as! [String: Any]
            precondition(data["requestUri"] as? String == "https://\(project).firebaseapp.com")
            let form = fields(Data((data["postBody"] as! String).utf8))
            precondition(form["providerId"] == "google.com" && form["id_token"]!.hasSuffix(".synthetic"))
            precondition(data["returnSecureToken"] as? Bool == true && data["idToken"] == nil)
            response = ["providerId": "google.com", "email": "test@example.invalid", "localId": "synthetic-owner",
                        "idToken": "first", "refreshToken": "test+token/=", "expiresIn": "60"]
        case "securetoken.googleapis.com":
            precondition(fields(body) == ["grant_type": "refresh_token", "refresh_token": "test+token/="])
            if refreshStatus != 200 { return (Data(), refreshStatus) }
            response = ["user_id": user, "id_token": "second", "refresh_token": "rotated", "expires_in": "3600"]
        default: preconditionFailure("Unexpected endpoint")
        }
        try onResponse?()
        return (try JSONSerialization.data(withJSONObject: response), 200)
    }
    let auth = CloudAuth(config: config, credentials: credentials, send: send)
    func open(_ url: URL, _ expected: String) -> URL {
        precondition(url.host == "accounts.google.com" && expected == scheme)
        let prior = requestFields
        requestFields = fields(Data(url.query!.utf8))
        precondition(requestFields["scope"] == "openid email" && requestFields["code_challenge_method"] == "S256")
        precondition(requestFields["code_verifier"] == nil && requestFields["response_type"] == "code")
        for key in ["state", "nonce", "code_challenge"] {
            precondition(requestFields[key]!.count >= 43 && requestFields[key] != prior[key])
        }
        callback = requestFields["redirect_uri"]!
        precondition(callback == scheme + ":/oauth2callback")
        return URL(string: callback + "?state=" + requestFields["state"]! + "&code=one%2Btime%2Fcode")!
    }
    for suffix in ["&code=another", "&state=another", "#extra"] {
        try await expect(.invalidResponse) {
            _ = try await auth.authorize { URL(string: open($0, $1).absoluteString + suffix)! }
        }
    }
    try await expect(.invalidResponse) {
        _ = try await auth.authorize { _, _ in URL(string: callback + "?state=wrong&code=anything")! }
    }
    try await expect(.cancelled) {
        _ = try await auth.authorize { URL(string: open($0, $1).absoluteString + "&error=access_denied")! }
    }
    try await expect(.cancelled) {
        _ = try await auth.authorize { url, scheme in auth.cancel(); return open(url, scheme) }
    }
    precondition(requests.isEmpty)
    staleNonce = true
    try await expect(.invalidResponse) { _ = try await auth.authorize(open: open) }
    precondition(requests == ["oauth2.googleapis.com"])
    staleNonce = false
    let first = try await auth.authorize(open: open)
    precondition(first.uid == user && first.idToken == "first" && credentials.records.isEmpty)
    try auth.save(first)
    let restarted = CloudAuth(config: config, credentials: credentials, send: send)
    let stored = try restarted.restore()!
    precondition(stored.uid == user && stored.idToken == "first")
    let second = try await restarted.refreshed(stored)
    precondition(second.idToken == "second")
    let pending = try restarted.restore()
    precondition(pending?.idToken == "first")
    try restarted.save(second)
    let count = requests.count
    _ = try await restarted.refreshed(second)
    precondition(requests.count == count)
    user = "someone-else"
    try await expect(.expired) { _ = try await restarted.refreshed(first) }
    user = "synthetic-owner"
    refreshStatus = 400
    try await expect(.expired) { _ = try await restarted.refreshed(first) }
    refreshStatus = 503
    try await expect(.unavailable) { _ = try await restarted.refreshed(first) }
    refreshStatus = 200
    credentials.locked = true
    try await expect(.keychain) { try restarted.save(first) }
    try await expect(.keychain) { try restarted.signOut() }
    credentials.locked = false
    onResponse = { try restarted.signOut() }
    try await expect(.cancelled) { _ = try await restarted.refreshed(first) }
    precondition(credentials.records.isEmpty)
    credentials.records[project] = Data("corrupt".utf8)
    try await expect(.keychain) { _ = try restarted.restore() }
    print("PASS • Google PKCE, state, nonce, project checks, deferred session save, token rotation and sign-out")
}
