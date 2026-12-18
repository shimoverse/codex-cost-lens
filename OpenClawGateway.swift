import Foundation
import Darwin

// Ask the installed CLI to authenticate. No gateway token, transcript or config
// file needs to pass through ChatGPT Cost Lens. Call on a background queue.
enum OpenClawGateway {
    enum Failure: Error { case missingCLI, unsupportedMode, unavailable }
    static let sessionLimit = 1000

    private static let systemBins = ["/opt/homebrew/bin", "/usr/local/bin"]

    // Finder launches do not inherit the user's shell path. Allow npm symlinks
    // but never look up a command relative to the working folder.
    static func isExecutable(_ url: URL) -> Bool {
        guard url.isFileURL, url.baseURL == nil, (url.host ?? "").isEmpty,
              url.query == nil, url.fragment == nil, !url.hasDirectoryPath,
              url.lastPathComponent == "openclaw", url.path.hasPrefix("/"),
              !url.path.contains(":"), url.path.rangeOfCharacter(from: .controlCharacters) == nil,
              !url.pathComponents.contains(".."), !url.pathComponents.contains("."),
              FileManager.default.isExecutableFile(atPath: url.path) else { return false }
        return (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private static func defaultCLI() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let userBins = [".openclaw/bin", ".local/bin", ".npm-global/bin", ".volta/bin"]
        let bins = systemBins + userBins.map { home.appendingPathComponent($0).path }
        return bins.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent("openclaw") }.first(where: isExecutable)
    }

    static func fetch(day: String, timeZone: TimeZone = .current) throws -> Data {
        try fetch(day: day, timeZone: timeZone, executable: nil)
    }

    static func fetch(day: String, timeZone: TimeZone, executable: URL?) throws -> Data {
        guard let cli = executable ?? defaultCLI() else { throw Failure.missingCLI }
        return try request(day: day, timeZone: timeZone, cli: cli, timeout: 25, maxBytes: 16 * 1024 * 1024)
    }

    static func request(day: String, timeZone: TimeZone, cli: URL, timeout: TimeInterval, maxBytes: Int) throws -> Data {
        guard isExecutable(cli) else { throw Failure.missingCLI }
        guard day.utf8.count == 10,
              day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
        else { throw Failure.unavailable }
        // --port selects loopback, but remote profiles can still supply remote
        // credentials. Confirm local mode before making any gateway request.
        let deadline = DispatchTime.now() + timeout
        guard let mode = try? run(cli, ["config", "get", "gateway.mode", "--json"], deadline: deadline, maxBytes: 1024),
              (try? JSONDecoder().decode(String.self, from: mode)) == "local" else { throw Failure.unsupportedMode }

        let parameters: [String: Any] = [
            "startDate": day, "endDate": day, "mode": "specific", "timeZone": timeZone.identifier,
            "agentScope": "all", "groupBy": "family", "limit": sessionLimit, "includeContextWeight": false
        ]
        let params = try JSONSerialization.data(withJSONObject: parameters)
        return try run(cli, ["gateway", "call", "sessions.usage", "--port", "18789",
                             "--params", String(decoding: params, as: UTF8.self), "--timeout", "15000", "--json"],
                       deadline: deadline, maxBytes: maxBytes)
    }

    private static func run(_ cli: URL, _ arguments: [String], deadline: DispatchTime, maxBytes: Int) throws -> Data {
        let task = Process(), output = Pipe()
        let bin = cli.deletingLastPathComponent().path
        task.executableURL = cli
        task.arguments = arguments
        task.currentDirectoryURL = URL(fileURLWithPath: "/")
        task.environment = ["HOME": NSHomeDirectory(), "NO_COLOR": "1", "OPENCLAW_LOG_LEVEL": "silent",
                            "PATH": ([bin] + systemBins + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")]
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = output
        let finished = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in finished.signal() }
        do { try task.run() } catch { throw Failure.unavailable }

        let reader = output.fileHandleForReading, pid = task.processIdentifier
        let ownGroup = getpgid(pid) == pid
        var complete = false
        defer {
            // Node wrappers can leave a descendant holding stdout open. Limit
            // cleanup to the process group created for this command.
            if !complete {
                if ownGroup { kill(-pid, SIGKILL) }
                else if task.isRunning { kill(pid, SIGKILL) }
            }
            try? reader.close()
        }

        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 65_536), data = Data()
        while true {
            let now = DispatchTime.now()
            guard now < deadline else { throw Failure.unavailable }
            let ms = Int32(clamping: (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000)
            let ready = poll(&descriptor, 1, ms)
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { throw Failure.unavailable }
            let count = read(descriptor.fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0, data.count + count <= maxBytes else { throw Failure.unavailable }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        guard finished.wait(timeout: deadline) == .success, task.terminationStatus == 0,
              !data.isEmpty else { throw Failure.unavailable }
        complete = true
        return data
    }
}
