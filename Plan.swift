import Foundation

struct Plan: Equatable {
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
    var dayCount: Int { Calendar.billing.dateComponents([.day], from: from, to: to).day ?? 0 }
    var lastDay: Date { Calendar.billing.date(byAdding: .day, value: -1, to: to)! }
}
