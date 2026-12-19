import Foundation

// Emit only quota metadata. No access tokens, raw account or credit IDs,
// conversation data or file paths travel to the history database.
@main
enum Probe {
    struct Check: Encodable {
        let scope: String
        let at: Double
        let left, due: Double?
        let saved: Int?
        let grants: [AccountStatus.Grant]
        let plan: String?
    }

    struct Sample: Encodable {
        let at, left, due: Double
        let legacy: Bool
        let plan: String?
    }

    struct Batch: Encodable {
        let samples: [Sample]
        let complete: Bool
    }

    static func main() throws {
        let encoder = JSONEncoder()
        if CommandLine.arguments.count == 1 {
            guard UserDefaults(suiteName: "local.costlens.CodexMeter")?.bool(forKey: "online") == true else {
                exit(2)
            }
            guard let report = try? AccountReader.read(), let scope = report.syncID else { exit(3) }
            let check = Check(scope: scope, at: report.checked.timeIntervalSince1970,
                              left: report.weekly?.remaining, due: report.weekly?.resets.timeIntervalSince1970,
                              saved: report.available, grants: report.grants, plan: report.planType)
            FileHandle.standardOutput.write(try encoder.encode(check))
            return
        }

        guard CommandLine.arguments.dropFirst() == ["--archive"],
              let scope = readLine(), scope.count == 64 else { exit(1) }
        let legacy = readLine() == "legacy"
        while let path = readLine() {
            var samples = [Sample]()
            let complete = readWeeklyHistory(URL(fileURLWithPath: path)) { reading, owner, plan in
                guard owner == scope || (legacy && owner == nil) else { return }
                samples.append(Sample(at: reading.recorded.timeIntervalSince1970, left: reading.remaining,
                                      due: reading.resets.timeIntervalSince1970, legacy: owner == nil, plan: plan))
            }
            // Only mark complete files as indexed. A truncated archive can be retried.
            var line = try encoder.encode(Batch(samples: samples, complete: complete))
            line.append(10)
            FileHandle.standardOutput.write(line)
        }
    }
}
