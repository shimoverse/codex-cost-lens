import Foundation

// This is a one-off comparison of visible text. It never produces a priced
// Event. Keep the selected branch only and discard content after counting it.
struct VisibleEstimate: Equatable {
    var input = 0
    var output = 0
    var messages = 0
}

enum ChatExport {
    enum Failure: Error { case unsupported, tooLarge, empty }
    private static let maxPart = 64 * 1024 * 1024
    private static let maxTotal = 256 * 1024 * 1024
    private typealias Object = [String: Any]

    static func estimate(_ file: URL, period: Period, now: Date = Date()) throws -> VisibleEstimate {
        guard file.isFileURL else { throw Failure.unsupported }
        let flags = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink != true else { throw Failure.unsupported }
        var result = VisibleEstimate()
        var seen = Set<String>()
        func consume(_ data: Data) throws {
            try autoreleasepool {
                guard let chats = try JSONSerialization.jsonObject(with: data) as? [Object] else {
                    throw Failure.unsupported
                }
                for chat in chats {
                    guard let nodes = chat["mapping"] as? [String: Object],
                          let selected = chat["current_node"] as? String else { continue }
                    var branch = [Object](), visited = Set<String>()
                    var id = selected
                    while let node = nodes[id], visited.insert(id).inserted {
                        if let message = node["message"] as? Object { branch.append(message) }
                        if node["parent"] is NSNull {
                            for message in branch {
                                accumulate(message, period: period, now: now, seen: &seen, result: &result)
                            }
                            break
                        }
                        guard let parent = node["parent"] as? String else { break }
                        id = parent
                    }
                }
            }
        }

        switch file.pathExtension.lowercased() {
        case "json":
            guard let bytes = flags.fileSize, bytes <= maxPart else { throw Failure.tooLarge }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: maxPart + 1), data.count <= maxPart else { throw Failure.tooLarge }
            try consume(data)
        case "zip":
            // Read named JSON streams only. No files are extracted or opened
            // by a shell. Never pass a wildcard or user-supplied option.
            let listing = try unzip(["-Z1", file.path], limit: 4 * 1024 * 1024)
            let members = String(decoding: listing, as: UTF8.self).split(separator: "\n").map(String.init).filter {
                $0.utf8.count < 1024 && $0.range(of: #"^(?:[a-zA-Z0-9_][a-zA-Z0-9_ .-]*/)*conversations(?:[-_][0-9]+)?\.json$"#,
                         options: .regularExpression) != nil
            }
            guard !members.isEmpty, members.count <= 64, Set(members).count == members.count else { throw Failure.unsupported }
            var remaining = maxTotal
            for name in members {
                let data = try unzip(["-p", file.path, name], limit: min(remaining, maxPart))
                remaining -= data.count
                try consume(data)
            }
        default: throw Failure.unsupported
        }
        guard result.messages > 0 else { throw Failure.empty }
        return result
    }

    private static func accumulate(_ message: Object, period: Period, now: Date,
                                   seen: inout Set<String>, result: inout VisibleEstimate) {
        guard let id = message["id"] as? String, !id.isEmpty,
              let role = (message["author"] as? Object)?["role"] as? String,
              role == "assistant" || role == "user",
              let ts = message["create_time"] as? NSNumber,
              CFGetTypeID(ts) != CFBooleanGetTypeID(),
              ts.doubleValue >= period.from.timeIntervalSince1970,
              ts.doubleValue < period.to.timeIntervalSince1970, ts.doubleValue <= now.timeIntervalSince1970,
              let content = message["content"] as? Object,
              let type = content["content_type"] as? String, ["text","multimodal_text"].contains(type),
              let parts = content["parts"] as? [Any] else { return }
        if let recipient = message["recipient"], !(recipient is NSNull), recipient as? String != "all" { return }
        if let channel = message["channel"], !(channel is NSNull), channel as? String != "final" { return }
        if let hidden = (message["metadata"] as? Object)?["is_visually_hidden_from_conversation"],
           hidden as? Bool != false { return }
        let characters = parts.compactMap { $0 as? String }.reduce(0) { $0 + $1.count }
        guard characters > 0, seen.insert(id).inserted else { return }
        // OpenAI's rough English heuristic, rounded up per message.
        let estimate = (characters + 3) / 4
        if role == "user" { result.input += estimate } else { result.output += estimate }
        result.messages += 1
    }

    private static func unzip(_ arguments: [String], limit: Int) throws -> Data {
        let task = Process(), stream = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        task.arguments = arguments
        task.environment = ["LANG": "C"]
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = stream
        try task.run()
        let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timeout)
        let reader = stream.fileHandleForReading
        defer {
            timeout.cancel()
            try? reader.close()
            if task.isRunning { task.terminate() }
        }
        var data = Data()
        while let chunk = try reader.read(upToCount: 131072), !chunk.isEmpty {
            guard data.count + chunk.count <= limit else { throw Failure.tooLarge }
            data.append(chunk)
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw Failure.unsupported }
        return data
    }
}
