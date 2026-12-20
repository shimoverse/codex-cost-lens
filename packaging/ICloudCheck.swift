// Only included in the optional device check. Never start the app, read Codex
// or load existing settings. This scope cannot match a user/workspace pair.
import Foundation

@main struct ICloudCheck {
    static func main() async {
        let args = CommandLine.arguments
        guard args.count == 3, let run = UUID(uuidString: args[1]), ["first", "second"].contains(args[2]) else {
            print("Pass the same test UUID on both Macs followed by first or second.")
            exit(2)
        }
        let access = ICloudAccess.system()
        guard access.entitled, let apple = access.identity() else {
            print(access.entitled ? "iCloud Drive is unavailable for this user." : "iCloud signing is missing.")
            exit(3)
        }
        let scope = digest("CostLens.sample." + run.uuidString)
        let first = args[2] == "first"
        let device = first ? UUID(uuidString: "AAAAAAAA-AAAA-4AAA-AAAA-AAAAAAAAAAAA")! :
                             UUID(uuidString: "BBBBBBBB-BBBB-4BBB-BBBB-BBBBBBBBBBBB")!
        let now = Date()
        let counts = Counts(input_tokens: 100, cached_input_tokens: 10, cache_write_input_tokens: nil,
                            output_tokens: 20, total_tokens: 120)
        var local = Snapshot(date: now)
        for id in ["duplicate", args[2]] {
            local.events.append(Event(date: now.addingTimeInterval(-60), model: "gpt-6.2-sol",
                                      counts: counts, cumulative: 0, identity: digest(id),
                                      hermes: false, owner: scope))
        }
        let sample = Plan(day: 20, price: 20)!
        let plan = first ? ICloudPlan(value: sample, zone: "UTC", edited: now, origin: device) : nil
        do {
            let result = try await ICloudDrive(access).exchange(apple: apple, scope: scope, device: device,
                                                                local: local, plan: plan, checked: now)
            guard result.count == 2, !result.waiting else {
                print("Local sample ready. Waiting for the other Mac. Repeat after iCloud transfers the files.")
                exit(4)
            }
            guard result.plan?.value == sample, result.snapshot.events.count == 3 else {
                print("The sample plan or combined request count did not match.")
                exit(5)
            }
            print("PASS • 2 Macs, 1 shared plan, 3 distinct requests from 4 sample records.")
        } catch {
            let issue = error as NSError
            print("iCloud sample failed (\(issue.domain) \(issue.code)).")
            exit(6)
        }
    }
}
