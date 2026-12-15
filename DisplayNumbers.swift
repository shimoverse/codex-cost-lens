import Foundation

// English suffixes in the menu, regardless of the system's compact notation.
// Keep the original counts and prices for calculations and exact-value tooltips.
private let english = Locale(identifier: "en_US")

func stamp(_ date: Date, calendar: Calendar = .billing) -> String {
    var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
    format.timeZone = calendar.timeZone
    return date.formatted(format)
}

func range(_ p: Period) -> String {
    let start = stamp(p.from, calendar: p.calendar)
    if p.dayCount == 1 { return start }
    return start + " – " + stamp(p.lastDay, calendar: p.calendar)
}

// Both summaries come from one snapshot and end today. Show what the
// non-overlapping days contributed before rounding the two headline prices.
func rollingDetail(_ rolling: Period, comparedTo cycle: Period) -> String? {
    guard rolling.hasEstimate, rolling.to == cycle.to else { return nil }
    if rolling.from == cycle.from { return "Same dates as this cycle" }
    let modeled = rolling.history?.tokens != cycle.history?.tokens
    if !modeled && rolling.requests == cycle.requests { return "Same priced requests as this cycle" }
    let difference = estimateUSD(abs(rolling.estimateTotal - cycle.estimateTotal), modeled: modeled)
    if rolling.from < cycle.from {
        return "Includes " + difference + " before " + stamp(cycle.from, calendar: cycle.calendar)
    }
    // On day 31 the rolling range excludes the first day of the cycle.
    return "Excludes " + difference + " from " + stamp(cycle.from, calendar: cycle.calendar)
}

func estimateUSD(_ amount: Double, modeled: Bool) -> String {
    modeled ? "≈" + usd(amount, whole: amount >= 10) : usd(amount)
}

extension Period {
    var estimateLabel: String {
        hasEstimate ? estimateUSD(estimateTotal, modeled: history != nil) : "—"
    }

    var estimateDescription: String {
        guard hasEstimate else { return "No estimate" }
        guard let history else { return exactUSD(total, detailed: true) }
        return "About " + exactUSD(estimateTotal) + " including about " + exactUSD(history.cost) + " from account history"
    }
}

func compactCount(_ value: Double) -> String {
    value.formatted(.number.locale(english).notation(.compactName).precision(.fractionLength(0...2)))
}

func compactCount<T: BinaryInteger>(_ value: T) -> String {
    compactCount(Double(value))
}

func exactUSD(_ value: Double, detailed: Bool = false) -> String {
    value.formatted(.currency(code: "USD").locale(english)
        .precision(.fractionLength(2...(detailed ? 8 : 2))))
}

func usd(_ value: Double, whole: Bool = false, detailed: Bool = false) -> String {
    if abs(value) >= 1_000 { return "$" + compactCount(value) }
    if whole { return value.formatted(.currency(code: "USD").locale(english).precision(.fractionLength(0))) }
    if !detailed && value > 0 && value < 0.005 { return "<$0.01" }
    return exactUSD(value, detailed: detailed)
}
