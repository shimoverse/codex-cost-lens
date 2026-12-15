import Foundation

// An optional, local Hermes observer writes only these fields. Never read Hermes
// transcripts, session totals or credentials to infer subscription usage.
enum Hermes {
    private struct Sample: Decodable {
        let id: String
        let ended: Double
        let model: String
        let prompt, cached, writes, output: Int
    }
    private struct Detail: Decodable {
        let effort: String?
        let reasoning: Int?
    }
    private struct Delivery: Decodable {
        let served: String
        var speed: ServedSpeed {
            switch served {
            case "fast": .fast
            case "standard": .standard
            default: .unknown
            }
        }
    }

    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Cost Lens/Hermes", isDirectory: true)

    static func scan(root: URL = directory) -> [Event] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let now = Date(), cutoff = now.addingTimeInterval(-135 * 86400)
        guard (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys))
        else { return [] }

        let decoder = JSONDecoder()
        var seen = [String:Int]()
        var events = [Event]()
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard file.lastPathComponent.range(of: #"^usage-[0-9]{4}-[0-9]{2}-[0-9]{2}\.jsonl$"#, options: .regularExpression) != nil,
                  let info = try? file.resourceValues(forKeys: keys),
                  info.isSymbolicLink == false, info.isRegularFile == true,
                  let size = info.fileSize, size <= 16 * 1024 * 1024,
                  let modified = info.contentModificationDate, modified >= cutoff,
                  let data = try? Data(contentsOf: file) else { continue }
            for line in data.split(separator: 10) where line.count < 512 {
                guard let item = try? decoder.decode(Sample.self, from: line),
                      item.id.utf8.count == 64, item.id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                      (cutoff.timeIntervalSince1970...now.timeIntervalSince1970).contains(item.ended),
                      [item.prompt, item.cached, item.writes, item.output].allSatisfy({ (0...100_000_000).contains($0) }),
                      item.prompt > 0, item.cached + item.writes <= item.prompt else { continue }
                let counts = Counts(input_tokens: item.prompt, cached_input_tokens: item.cached,
                                    cache_write_input_tokens: item.writes, output_tokens: item.output,
                                    total_tokens: item.prompt + item.output)
                let detail = try? decoder.decode(Detail.self, from: line)
                let speed = (try? decoder.decode(Delivery.self, from: line))?.speed ?? .unknown
                let event = Event(date: Date(timeIntervalSince1970: item.ended),
                                  model: prices[item.model] != nil ? item.model : "unknown", counts: counts,
                                  cumulative: item.prompt + item.output, identity: item.id, hermes: true,
                                  effort: ReasoningEffort(detail?.effort), reasoningTokens: detail?.reasoning,
                                  speed: speed)
                if let index = seen[item.id] {
                    // A replay can report a later completion time. The stable
                    // request ID, model and counters identify the same work.
                    events[index].fillDetails(from: event)
                    continue
                }
                seen[item.id] = events.count
                events.append(event)
            }
        }
        return events
    }
}
