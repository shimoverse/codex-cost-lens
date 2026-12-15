import Foundation
import CryptoKit

func digest(_ value: String) -> String {
    let hex = Array("0123456789abcdef".utf8)
    return String(decoding: SHA256.hash(data: Data(value.utf8)).flatMap { [hex[Int($0 >> 4)], hex[Int($0 & 15)]] }, as: UTF8.self)
}

func syncScope(_ owner: String?, _ workspace: String?) -> String? {
    guard let owner, let workspace, [owner, workspace].allSatisfy({
        !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.contains("\0")
    }) else { return nil }
    return digest(owner + "\0" + workspace)
}

// The signed-in Codex CLI handles authentication. Only read methods are sent.
struct AccountStatus {
    let checked: Date
    let weekly: WeeklyUsage?
    let available: Int?
    let nextExpiry: Date?
    let scope: String?
    var syncID: String? = nil

    private struct Reply: Decodable {
        struct Window: Decodable {
            let usedPercent: Double?
            let windowDurationMins: Int?
            let resetsAt: Double?
        }
        struct Limits: Decodable {
            let limitId: String?
            let primary, secondary: Window?
        }
        struct Credits: Decodable {
            struct Detail: Decodable {
                let status: String?
                let expiresAt: Double?
            }
            let availableCount: Int?
            let credits: [Detail]?
        }
        let accountId: String?
        let rateLimits: Limits?
        let rateLimitsByLimitId: [String: Limits]?
        let rateLimitResetCredits: Credits?
    }

    static func parse(_ data: Data, now: Date = Date(), user: String? = nil) throws -> Self {
        let result = try JSONDecoder().decode(Reply.self, from: data)
        let main = result.rateLimitsByLimitId?["codex"] ?? result.rateLimits
        var weekly: WeeklyUsage?
        if let main, main.limitId == nil || main.limitId == "codex" {
            for item in [main.primary, main.secondary].compactMap({ $0 }) {
                guard item.windowDurationMins == 10080, let used = item.usedPercent,
                      (0...100).contains(used), let epoch = item.resetsAt,
                      epoch > now.timeIntervalSince1970, epoch <= now.timeIntervalSince1970 + 8*86400 else { continue }
                weekly = WeeklyUsage(used: used, recorded: now, resets: Date(timeIntervalSince1970: epoch))
                break
            }
        }
        let credits = result.rateLimitResetCredits
        let balance = credits?.availableCount.flatMap { $0 >= 0 ? $0 : nil }
        let expiration = credits?.credits?.compactMap { detail -> Date? in
            guard detail.status == "available", let time = detail.expiresAt,
                  time > now.timeIntervalSince1970 else { return nil }
            return Date(timeIntervalSince1970: time)
        }.min()
        guard weekly != nil || balance != nil else { throw ReadFailure.noData }
        // A local key separates manual histories when the CLI changes accounts.
        let scope = result.accountId.flatMap { id -> String? in
            guard !id.isEmpty else { return nil }
            return SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        return Self(checked: now, weekly: weekly, available: balance,
                    nextExpiry: (balance ?? 0) > 0 ? expiration : nil, scope: scope, syncID: syncScope(user, result.accountId))
    }

    func fresh(_ now: Date) -> Bool {
        checked <= now && now.timeIntervalSince(checked) < 300
    }
}

enum ReadFailure: Error {
    case noCLI, noData, unexpectedReply
}

enum AccountReader {
    static let paths = [
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/Applications/Codex.app/Contents/Resources/codex",
        "/opt/homebrew/bin/codex",
        "/usr/local/bin/codex"
    ]

    private struct Identity: Decodable {
        struct Account: Decodable { let type: String }
        let account: Account?
        let userId: String?
        struct Routing: Decodable { let chatgptAccountId: String }
        let workspaceRouting: Routing?

        var user: String? { account?.type == "chatgpt" ? userId : nil }
        var scope: String? { syncScope(user, workspaceRouting?.chatgptAccountId) }
    }

    static func read() throws -> AccountStatus {
        try withClient { request in
            let limits = try request(2, "account/rateLimits/read", ["excludeResetCreditDetails": false])
            // Older clients may still show limits without a verifiable identity.
            let identity = try? JSONDecoder().decode(Identity.self,
                from: request(3, "account/read", ["refreshToken": false]))
            var status = try AccountStatus.parse(limits, user: identity?.user)
            if let routed = identity?.workspaceRouting?.chatgptAccountId, let scope = status.scope {
                if digest(routed) != scope { throw ReadFailure.noData }
            } else { status.syncID = nil }
            return status
        }
    }

    // Keep optional history independent of the live quota. The daily report has
    // no account field, so check the signed-in identity on both sides of the read.
    static func readActivity(for scope: String) throws -> AccountActivity {
        try withClient { request in
            func verify(_ id: Int) throws {
                let data = try request(id, "account/read", ["refreshToken": false])
                guard try JSONDecoder().decode(Identity.self, from: data).scope == scope else {
                    throw ReadFailure.noData
                }
            }
            try verify(2)
            let data = try request(3, "account/usage/read", [:])
            try verify(4)
            return try AccountActivity(data, scope: scope)
        }
    }

    private static func withClient<T>(_ operation: ((Int, String, [String: Any]) throws -> Data) throws -> T) throws -> T {
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw ReadFailure.noCLI
        }
        let task = Process()
        let input = Pipe(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = ["app-server", "--stdio"]
        task.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timeout)
        let writer = input.fileHandleForWriting
        let reader = output.fileHandleForReading
        defer {
            timeout.cancel()
            try? writer.close()
            try? reader.close()
            if task.isRunning { task.terminate() }
        }
        func send(_ message: [String: Any]) throws {
            var packet = try JSONSerialization.data(withJSONObject: message)
            packet.append(10)
            try writer.write(contentsOf: packet)
        }
        var buffer = Data()
        func response(_ expected: Int) throws -> Data {
            while true {
                if let newline = buffer.firstIndex(of: 10) {
                    let line = buffer[..<newline]
                    buffer.removeSubrange(...newline)
                    guard let item = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          item["id"] as? Int == expected, item["method"] == nil else { continue }
                    guard let value = item["result"] as? [String: Any] else { throw ReadFailure.unexpectedReply }
                    return try JSONSerialization.data(withJSONObject: value)
                }
                let chunk = reader.availableData
                guard !chunk.isEmpty, buffer.count + chunk.count <= 4_194_304 else { throw ReadFailure.unexpectedReply }
                buffer.append(chunk)
            }
        }
        try send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [
            "clientInfo": ["name": "cost_lens", "title": "Cost Lens", "version": Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.7.0"]
        ]])
        _ = try response(1)
        try send(["jsonrpc": "2.0", "method": "initialized"])
        return try operation { id, method, params in
            try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
            return try response(id)
        }
    }
}

// An available balance can fall through expiry. Only explicit entries count as used.
struct ResetLog {
    let defaults: UserDefaults
    private let key: String
    init(scope: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.key = "resetLog." + scope
    }
    func recent(now: Date = Date(), calendar: Calendar = .current) -> [Date] {
        let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now))!
        return (defaults.array(forKey: key) as? [Date] ?? [])
            .filter { $0 >= start && $0 <= now }.sorted(by: >)
    }
    func store(_ dates: [Date]) { defaults.set(dates, forKey: key) }
}
