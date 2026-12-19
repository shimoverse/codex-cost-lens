import Foundation

// Keep a model's rank and color fixed across dates, even on days it was not used.
extension Period {
    var modelsByCost: [String] {
        models.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }
}

func modelTitle(_ model: String) -> String {
    guard model.hasPrefix("gpt-"), let split = model.lastIndex(of: "-"),
          split > model.index(model.startIndex, offsetBy: 3) else { return model }
    return model[..<split].uppercased() + " " + model[model.index(after: split)...].capitalized
}

enum DailyMetric: String, CaseIterable {
    case cost = "Cost", models = "By model", messages = "Messages"
}

enum DailySeries: Hashable {
    case cost, model(String), other, prompts, replies

    var title: String {
        switch self {
        case .cost: "API cost"
        case .model(let name): modelTitle(name)
        case .other: "Other"
        case .prompts: "Prompts"
        case .replies: "Replies"
        }
    }
}

struct DailyChart {
    let days: [DailyCost]
    let models: [String]
    let metrics: [DailyMetric]
    let legend: [DailySeries]
    let metric: DailyMetric

    init(_ period: Period, showing requested: DailyMetric) {
        days = period.dailyCosts
        models = period.modelsByCost
        var options = [DailyMetric]()
        if period.hasEstimate { options.append(.cost) }
        if !models.isEmpty { options.append(.models) }
        if period.prompts + period.replies > 0 { options.append(.messages) }
        metrics = options
        metric = options.contains(requested) ? requested : options.first ?? .cost
        switch metric {
        case .cost: legend = [.cost]
        case .messages: legend = [.prompts, .replies]
        case .models:
            // Always leave room for unattributed spend. A day's full breakdown
            // remains available even when a small model is grouped in Other.
            let extra = models.count > 3 || (period.history != nil && models.count > 2)
            let named = models.prefix(extra ? 2 : 3).map(DailySeries.model)
            legend = named + (extra || period.history != nil ? [.other] : [])
        }
    }

    struct Segment: Identifiable {
        let id: DailySeries
        let start, amount: Double
        var end: Double { start + amount }
    }

    func segments(for day: DailyCost) -> [Segment] {
        var start = 0.0
        return legend.compactMap { series in
            let value: Double
            switch series {
            case .cost: value = day.total
            case .prompts: value = Double(day.prompts)
            case .replies: value = Double(day.replies)
            case .model(let name): value = day.models[name] ?? 0
            case .other:
                value = day.models.reduce(day.estimatedCost) { sum, entry in
                    legend.contains(.model(entry.key)) ? sum : sum + entry.value
                }
            }
            guard value > 0 else { return nil }
            defer { start += value }
            return Segment(id: series, start: start, amount: value)
        }
    }

    func value(_ day: DailyCost) -> Double {
        metric == .messages ? Double(day.prompts + day.replies) : day.total
    }

    var latest: Int {
        days.lastIndex { value($0) > 0 } ?? 0
    }
}
