import Foundation

// A comparison is ephemeral. Changing the account or date range starts a fresh one.
struct ComparisonScope: Hashable {
    private let start, end: Date
    private let account: String?

    init(period: Period, account: String?) {
        start = period.from
        end = period.to
        self.account = account
    }
}

// Standard hosted search, GPT-Live-1.1 active time and GPT-Image-2.6 output.
// https://developers.openai.com/api/docs/pricing
enum ComparisonRates {
    static let search = 0.01
    static let voiceMinute = 0.05
    static let imageToken = 0.00003
}

struct ComparisonQuote {
    let standardModel, fastModel, extras: Double
    var standard: Double { standardModel + extras }
    var fast: Double { fastModel + extras }

    var doublesModelCost: Bool {
        standardModel > 0 && abs(fastModel / standardModel - 2) < 1e-9
    }

    func needsRecordedTotal(_ period: Period) -> Bool {
        extras > 0 || (period.confirmedFast > 0 && period.confirmedFast < period.requests)
            || (period.total != standardModel && period.total != fastModel)
    }
}

struct ComparisonDraft: Equatable {
    var model = "gpt-6.3-astra"
    var input = "", output = ""
    // nil follows the live count. An edited zero deliberately overrides it.
    var searches: String?
    var minutes = "", imageTokens = ""

    enum Issue: String, Error {
        case model = "Choose a model with both prices."
        case tokens = "Use whole numbers for input and output tokens."
        case searches = "Use a whole number of web searches."
        case minutes = "Enter minutes with up to two decimal places."
        case image = "Use a whole number of image output tokens."
    }

    private func count(_ text: String) -> Int? {
        if text.isEmpty { return 0 }
        guard text.utf8.count <= 9, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(text)
    }

    private func duration(_ locale: Locale) -> Double? {
        if minutes.isEmpty { return 0 }
        guard minutes.utf8.count <= 12 else { return nil }
        let parts = minutes.components(separatedBy: locale.decimalSeparator ?? ".")
        guard parts.count <= 2, let whole = count(parts[0]) else { return nil }
        if parts.count == 1 { return Double(whole) }
        guard parts[1].utf8.count <= 2, let fraction = count(parts[1]), !parts.joined().isEmpty else { return nil }
        return Double(whole) + Double(fraction) / (parts[1].count == 1 ? 10 : 100)
    }

    // A text sample can span many chats. Its aggregate size must never trigger
    // a per-request long-context premium. Assume fresh, short-context text.
    func quote(recorded: Period?, locale: Locale = .current) -> Result<ComparisonQuote, Issue> {
        let standard, fast: Double
        if let recorded {
            standard = recorded.standardTotal
            fast = recorded.fastTotal
        } else {
            guard let prompt = count(input), let reply = count(output) else { return .failure(.tokens) }
            guard let base = prices[model], let priority = fastPrices[model] else { return .failure(.model) }
            standard = (Double(prompt) * base.0 + Double(reply) * base.2) / 1e6
            fast = (Double(prompt) * priority.0 + Double(reply) * priority.2) / 1e6
        }
        guard let calls = count(searches ?? String(recorded?.searchCount ?? 0)) else { return .failure(.searches) }
        guard let active = duration(locale) else { return .failure(.minutes) }
        guard let images = count(imageTokens) else { return .failure(.image) }
        let extras = Double(calls) * ComparisonRates.search + active * ComparisonRates.voiceMinute
            + Double(images) * ComparisonRates.imageToken
        return .success(ComparisonQuote(standardModel: standard, fastModel: fast, extras: extras))
    }
}
