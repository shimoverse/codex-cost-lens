import Foundation

struct Plan: Equatable, Codable {
    let day: Int
    let price: Double

    init?(day: Int, price: Double) {
        guard (1...31).contains(day), (0.01...100_000).contains(price) else { return nil }
        self.day = day
        self.price = (price * 100).rounded() / 100
    }

    static func load(_ defaults: UserDefaults = .standard) -> Plan? {
        Plan(day: defaults.integer(forKey: "renewal"), price: defaults.double(forKey: "price"))
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(day, forKey: "renewal")
        defaults.set(price, forKey: "price")
    }

    static func parseFee(_ text: String) -> Double? {
        let amount = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard amount.range(of: #"^[0-9]{1,6}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else {return nil}
        return Double(amount)
    }
}

extension Calendar {
    static var billing: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}

extension Period {
    var dayCount: Int {
        // Count calendar dates even when the local day began at 01:00.
        calendar.ordinality(of: .day, in: .era, for: to)! - calendar.ordinality(of: .day, in: .era, for: from)!
    }
    var lastDay: Date { calendar.startOfDay(for: to.addingTimeInterval(-1)) }
}

// Indices match Snapshot.windows. A rolling month and a billing cycle can
// cover the very same dates, but only the latter is compared with the fee.
enum MenuPeriod: Int {
    case current, previous, twoBack, threeBack, rolling, today

    static let past: [Self] = [.previous, .twoBack, .threeBack]
    static func choices(plan: Plan?) -> [Self] {
        plan == nil ? [.today, .rolling] : [.current, .today, .rolling]
    }

    static func selection(_ selected: Self?, plan: Plan?) -> Self {
        if let selected, plan != nil || !selected.isCycle { return selected }
        return plan == nil ? .rolling : .current
    }

    var isCycle: Bool { self != .today && self != .rolling }
    var label: String {
        switch self {
        case .current: "This cycle"
        case .rolling: "Last 30 days"
        case .today: "Today"
        default: "Past cycle"
        }
    }
}
