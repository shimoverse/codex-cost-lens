import Foundation

// The menu bar and the open panel must agree, even if scanning lags the live check.
struct QuotaDisplay {
    let percentage: String?
    let title: String
    let accessibility: String

    init(online: Bool, checking: Bool, report: AccountStatus?, now: Date) {
        guard online, let report, report.fresh(now), let weekly = report.weekly,
              weekly.valid(at: now), (0...100).contains(weekly.used) else {
            percentage = nil
            title = online && checking ? "…" : "—"
            let status = !online ? "online check off" : checking ? "checking" : "unavailable"
            accessibility = "ChatGPT Cost Lens, weekly Codex allowance on your ChatGPT plan, " + status
            return
        }
        let value = weekly.remaining
        let number: String
        if weekly.used < 100 && weekly.used > 99.9 { number = "<0.1" }
        else if weekly.used > 0 && weekly.used < 0.1 { number = ">99.9" }
        else { number = value.formatted(.number.precision(.fractionLength(0...1))) }
        title = number + "%"
        percentage = title
        accessibility = "ChatGPT Cost Lens, " + number + " percent of weekly Codex allowance remaining on your ChatGPT plan"
    }
}
