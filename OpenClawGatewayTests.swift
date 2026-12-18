import Foundation
import Darwin

func openClawGatewayTests() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("Cost Lens CLI \(UUID())")
    let cli = folder.appendingPathComponent("openclaw")
    let script = folder.appendingPathComponent("fake-cli")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }

    let zone = TimeZone(identifier: "America/Los_Angeles")!
    let day = "2026-11-01"
    func run(_ date: String? = nil, timeout: TimeInterval = 3, limit: Int = 512_000) throws -> Data {
        try OpenClawGateway.request(day: date ?? day, timeZone: zone, cli: cli, timeout: timeout, maxBytes: limit)
    }
    func expect(_ failure: OpenClawGateway.Failure, _ body: () throws -> Data) throws {
        do { _ = try body(); preconditionFailure("Expected gateway failure") }
        catch let error as OpenClawGateway.Failure { precondition(error == failure) }
    }
    func stub(_ body: String, mode: String = "local") throws {
        let shell = """
            #!/bin/sh
            set -eu
            test "$OPENCLAW_LOG_LEVEL" = silent
            if [ "$1" = config ]; then
              test "$*" = "config get gateway.mode --json"
              printf '%s' '"\(mode)"'
              exit 0
            fi
            \(body)

            """
        try Data(shell.utf8).write(to: script, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    }

    try expect(.missingCLI) { try run() }
    try fm.createDirectory(at: cli, withIntermediateDirectories: true)
    precondition(!OpenClawGateway.isExecutable(cli))
    try fm.removeItem(at: cli)
    try fm.createSymbolicLink(at: cli, withDestinationURL: script)
    try expect(.missingCLI) { try OpenClawGateway.fetch(day: day, timeZone: zone, executable: cli) }
    for mode in ["remote", "", "unexpected"] {
        try stub("touch \"$0.called\"", mode: mode)
        try expect(.unsupportedMode) { try run() }
        precondition(!fm.fileExists(atPath: cli.appendingPathExtension("called").path))
    }
    try expect(.missingCLI) { try OpenClawGateway.fetch(day: day, timeZone: zone, executable: script) }
    precondition(!OpenClawGateway.isExecutable(URL(string: "https://example.invalid/openclaw")!))
    var remote = URLComponents(url: cli, resolvingAgainstBaseURL: true)!
    remote.host = "remote"
    precondition(!OpenClawGateway.isExecutable(remote.url!))
    let artificialBin = folder.appendingPathComponent("elsewhere:injected")
    try fm.createDirectory(at: artificialBin, withIntermediateDirectories: false)
    let unsafe = artificialBin.appendingPathComponent("openclaw")
    try fm.createSymbolicLink(at: unsafe, withDestinationURL: script)
    precondition(!OpenClawGateway.isExecutable(unsafe))
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: script.path)
    precondition(!OpenClawGateway.isExecutable(cli))
    try stub("""
        test "$#" = 10
        test "$1 $2 $3 $4 $5 $6" = "gateway call sessions.usage --port 18789 --params"
        test "$8 $9 ${10}" = "--timeout 15000 --json"
        test "$PWD" = "/"
        test "${PATH%%:*}" = "${0%/*}"
        if read -r input; then exit 1; fi
        printf 'ignored diagnostic' >&2
        printf '%s' "$7"
        """)
    precondition(OpenClawGateway.isExecutable(cli))
    let data = try OpenClawGateway.fetch(day: day, timeZone: zone, executable: cli)
    let params = try JSONSerialization.jsonObject(with: data) as! NSDictionary
    let expected: NSDictionary = [
        "startDate": day, "endDate": day, "mode": "specific", "timeZone": zone.identifier,
        "agentScope": "all", "groupBy": "family", "includeContextWeight": false,
        "limit": OpenClawGateway.sessionLimit
    ]
    precondition(params == expected)
    try expect(.unavailable) { try run("2026-11-01 --url wss://example.invalid") }

    try stub("printf '{}'; exit 1")
    try expect(.unavailable) { try run() }
    try stub("exit 0")
    try expect(.unavailable) { try run() }
    try stub("exec /usr/bin/head -c 131072 /dev/zero")
    let multiChunk = try run(limit: 131072)
    precondition(multiChunk.count == 131072)
    try expect(.unavailable) { try run(limit: 131071) }

    // One wrapper exits leaving a pipe open. Another closes the pipe and hangs.
    try stub("""
        /bin/sleep 10 &
        echo "$!" > "$0.child"
        exit 0
        """)
    let start = DispatchTime.now()
    try expect(.unavailable) { try run(timeout: 0.7) }
    let raw = try String(contentsOf: cli.appendingPathExtension("child"), encoding: .utf8)
    let child = pid_t(raw.trimmingCharacters(in: .whitespacesAndNewlines))!
    for _ in 0..<100 where kill(child, 0) == 0 { usleep(10_000) }
    precondition(kill(child, 0) == -1 && errno == ESRCH)
    try stub("printf '{}'; exec 1>&-; exec /bin/sleep 10")
    try expect(.unavailable) { try run(timeout: 0.5) }
    precondition(DispatchTime.now() < start + 6)
    print("PASS • local OpenClaw CLI, daily scope, output limits, errors and blocked subprocess cleanup")
}
