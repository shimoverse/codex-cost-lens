import Charts
import SwiftUI

private let messageHelp = "Prompts and final replies found in Codex chats on this Mac. Excludes progress updates and subagent work."

private func messageCounts(_ prompts: Int, _ replies: Int) -> String {
    prompts.formatted() + (prompts == 1 ? " prompt" : " prompts") + " · " +
    replies.formatted() + (replies == 1 ? " reply" : " replies")
}

private extension DailyCost {
    var hasCost: Bool { requests > 0 || hasEstimate }
    var hasMessages: Bool { prompts + replies > 0 }
    var modelNames: [String] {
        models.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }
}

private extension DailyChart {
    func color(_ series: DailySeries) -> Color {
        switch series {
        case .cost, .prompts: accent
        case .replies: modelColor(1)
        case .model(let name): modelColor(models.firstIndex(of: name) ?? 0)
        case .other: Color(nsColor: .systemGray)
        }
    }
}

private struct DayModels: View {
    let day: DailyCost
    let chart: DailyChart

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(day.modelNames, id: \.self) { model in
                CostShareRow(title: modelTitle(model), amount: day.models[model] ?? 0,
                             total: day.total, color: chart.color(.model(model)))
            }
            if day.hasEstimate {
                CostShareRow(title: "Model unavailable", amount: day.estimatedCost, total: day.total,
                             color: chart.color(.other), approximate: true)
                    .help("Estimated from account tokens without a model name.")
            }
        }
    }
}

struct DailyCostsView: View {
    let period: Period
    @Binding var metric: DailyMetric
    let showMonth: () -> Void

    private func summaryItem(_ label: String, symbol: String, value: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: symbol).font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.85)
            Text(value).font(.system(size: 23, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue(help).help(help)
    }

    private func summary(_ chart: DailyChart) -> some View {
        let tokens = chart.days.reduce(Int64(0)) { $0 + min(Int64.max - $0, $1.tokens) }
        let count = period.prompts + period.replies
        return HStack(spacing: 12) {
            summaryItem("Estimated API cost", symbol: "dollarsign.circle", value: period.estimateLabel, help: period.estimateDescription)
            if count > 0 {
                summaryItem("Messages on this Mac", symbol: "bubble.left.and.bubble.right", value: compactCount(count),
                            help: messageCounts(period.prompts, period.replies) + "\n" + messageHelp)
            }
            if period.hasEstimate {
                summaryItem("Tokens", symbol: "square.stack.3d.up", value: compactCount(tokens),
                            help: tokens.formatted() + " input and output tokens")
            }
        }
    }

    private func key(_ chart: DailyChart) -> some View {
        HStack(spacing: 12) {
            if chart.metric == .cost {
                let mean = period.estimateTotal / Double(chart.days.count)
                Text("Daily average " + estimateUSD(mean, modeled: period.history != nil))
                    .foregroundStyle(.secondary).monospacedDigit()
                    .help("Average over all " + String(chart.days.count) + " calendar days")
            } else {
                ForEach(chart.legend, id: \.self) { series in
                    HStack(spacing: 5) {
                        Circle().fill(chart.color(series)).frame(width: 9, height: 9)
                        Text(series.title)
                    }.help(series == .other ? "Remaining models and costs without a model name. Select a day for details." : series.title)
                }
            }
        }.font(.callout).fixedSize()
    }

    private func controls(_ chart: DailyChart) -> some View {
        let selection = Binding(get: { chart.metric }, set: { metric = $0 })
        let picker = Picker("Chart", selection: selection) {
            ForEach(chart.metrics, id: \.self) { option in
                Text(option.rawValue).tag(option)
            }
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
        return Group {
            if chart.metrics.count == 1 {
                HStack {
                    Text(chart.metric.rawValue).font(.headline)
                    Spacer()
                    key(chart)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { picker; Spacer(minLength: 12); key(chart) }
                    VStack(alignment: .leading, spacing: 8) { picker; key(chart) }
                }
            }
        }
    }

    private func singleDay(_ day: DailyCost, _ chart: DailyChart) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if day.hasMessages {
                    Label(messageCounts(day.prompts, day.replies), systemImage: "paperplane")
                        .help(messageHelp).foregroundStyle(.secondary)
                }
                if day.hasCost {
                    Text("Cost by model").font(.headline)
                    DayModels(day: day, chart: chart)
                }
                Button(action: showMonth) {
                    Label("Show last 30 days", systemImage: "chart.bar")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.scrollBounceBehavior(.basedOnSize)
    }

    var body: some View {
        let chart = DailyChart(period, showing: metric)
        if chart.days.isEmpty || chart.metrics.isEmpty {
            ContentUnavailableView {
                Label("No activity for these dates", systemImage: "chart.bar")
            } actions: {
                if chart.days.count < 30 { Button("Show last 30 days", action: showMonth) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                summary(chart)
                Divider()
                if chart.days.count > 1 {
                    controls(chart)
                    DailyPlot(chart: chart, calendar: period.calendar)
                } else {
                    singleDay(chart.days[0], chart)
                }
            }.padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 20)
        }
    }
}

// Equal-width day indices also give empty dates a hit target across DST changes.
private struct DailyPlot: View {
    let chart: DailyChart
    let calendar: Calendar
    @State private var pinned: Int?
    @State private var hover: Int?
    @State private var showingModels = false
    @FocusState private var focused: Bool
    private var days: [DailyCost] { chart.days }
    private var index: Int { min(hover ?? pinned ?? chart.latest, days.count - 1) }

    private func step(_ delta: Int) {
        pinned = min(max(0, index + delta), days.count - 1)
        hover = nil
    }

    private var ticks: [Double] {
        let count = min(days.count, 6)
        return (0..<count).map { (Double($0 * (days.count - 1)) / Double(count - 1)).rounded() }
    }

    // Match the plot's equal-width columns, including the gaps between bars.
    // Let the chart own keyboard focus and the marks provide VoiceOver values.
    private var dayTargets: some View {
        HStack(spacing: 0) {
            ForEach(days.indices, id: \.self) { i in
                Button {
                    pinned = i
                    hover = nil
                    focused = true
                } label: {
                    Color.clear.contentShape(Rectangle())
                }.buttonStyle(.plain).focusable(false)
                    .onHover { inside in
                        if inside { hover = i }
                        else if hover == i { hover = nil }
                    }
            }
        }.accessibilityHidden(true)
    }

    private var plot: some View {
        let peak = days.map(chart.value).max() ?? 0
        let selected = index
        let isMessages = chart.metric == .messages
        return Chart {
            ForEach(days.indices, id: \.self) { i in
                let day = days[i]
                ForEach(chart.segments(for: day)) { segment in
                    RectangleMark(xStart: .value("Day", Double(i) - 0.37), xEnd: .value("Day", Double(i) + 0.37),
                                  yStart: .value("Value", segment.start), yEnd: .value("Value", segment.end))
                        .foregroundStyle(chart.color(segment.id))
                        .cornerRadius(chart.metric == .cost ? min(3, 50 / CGFloat(days.count)) : 0)
                        .accessibilityLabel(stamp(day.date, calendar: calendar) + ", " + segment.id.title)
                        .accessibilityValue(isMessages ? Int(segment.amount).formatted() : usd(segment.amount))
                }
            }
        }
        .chartXScale(domain: -0.5...(Double(days.count) - 0.5), range: .plotDimension(padding: 0))
        .chartYScale(domain: 0...max(0.00001, peak * 1.08))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                if let y = value.as(Double.self), !isMessages || y == y.rounded() {
                    AxisGridLine()
                    AxisValueLabel {
                        let tick = peak < 0.1 ? y.formatted(.number.precision(.fractionLength(0...7))) : compactCount(y)
                        Text((isMessages ? "" : "$") + tick).font(.caption).monospacedDigit()
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                if let x = value.as(Double.self), days.indices.contains(Int(x)) {
                    // At most six evenly spaced labels. Let the two outside
                    // dates use the chart margins instead of dropping them.
                    AxisValueLabel(centered: false, anchor: .top,
                                   collisionResolution: .disabled,
                                   horizontalSpacing: 5, verticalSpacing: 7) {
                        Text(stamp(days[Int(x)].date, calendar: calendar)).font(.caption)
                    }
                }
            }
        }
        .chartBackground { proxy in
            GeometryReader { reader in
                if let anchor = proxy.plotFrame {
                    let frame = reader[anchor]
                    let width = frame.width / CGFloat(days.count)
                    RoundedRectangle(cornerRadius: min(6, width / 3)).fill(accent.opacity(0.13))
                        .frame(width: width, height: frame.height)
                        .position(x: frame.minX + (CGFloat(selected) + 0.5) * width, y: frame.midY)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { reader in
                if let anchor = proxy.plotFrame {
                    let frame = reader[anchor]
                    dayTargets.frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .accessibilityLabel(isMessages ? "Daily messages on this Mac" : "Estimated daily API cost in USD")
    }

    private func navigation(_ delta: Int, symbol: String, title: String) -> some View {
        Button { step(delta) } label: {
            Image(systemName: symbol).frame(width: 22, height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!days.indices.contains(index + delta))
            .accessibilityLabel(title).help(title)
    }

    private func modelButton(_ day: DailyCost) -> some View {
        let names = day.modelNames
        let additional = names.count - 1
        let rowCount = names.count + (day.hasEstimate ? 1 : 0)
        let first = names.first.map(modelTitle) ?? "Model unavailable"
        let title = additional > 0 ? first + " + " + String(additional) : first
        return Button { showingModels = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "cpu")
                Text(title).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
            }.foregroundStyle(accent).contentShape(Rectangle())
        }.buttonStyle(.plain).help("View this day’s cost by model")
            .accessibilityLabel("Cost by model, " + title)
            .popover(isPresented: $showingModels) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Cost by model · " + stamp(day.date, calendar: calendar)).font(.headline)
                    ScrollView {
                        DayModels(day: day, chart: chart)
                    }.scrollBounceBehavior(.basedOnSize)
                        .frame(height: min(320, CGFloat(rowCount) * 54))
                }.padding(18).frame(width: 340)
            }
    }

    private var detail: some View {
        let day = days[index]
        var format = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        format.timeZone = calendar.timeZone
        let cost = estimateUSD(day.total, modeled: day.hasEstimate)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                navigation(-1, symbol: "chevron.left", title: "Previous day")
                // Keep the next arrow still as the weekday changes.
                Text(day.date.formatted(format)).fontWeight(.semibold)
                    .lineLimit(1).minimumScaleFactor(0.8).frame(width: 128)
                navigation(1, symbol: "chevron.right", title: "Next day")
                Spacer()
                if day.hasCost {
                    Text(cost).font(.headline).monospacedDigit()
                        .help(exactUSD(day.total, detailed: true) + (day.requests == 0 ? "" :
                            " · " + day.requests.formatted() + (day.requests == 1 ? " model request" : " model requests")))
                }
            }
            HStack(spacing: 14) {
                if day.hasMessages {
                    Label(compactCount(day.prompts) + (day.prompts == 1 ? " prompt" : " prompts"), systemImage: "arrow.up.circle")
                    Label(compactCount(day.replies) + (day.replies == 1 ? " reply" : " replies"), systemImage: "arrow.down.circle")
                } else if !day.hasCost {
                    Text("No activity for this day")
                } else if chart.metric == .messages {
                    Text("No local messages found")
                }
                if day.hasCost {
                    Text(compactCount(day.tokens) + " tokens").help(day.tokens.formatted() + " tokens")
                    Spacer(minLength: 0)
                    if !day.models.isEmpty { modelButton(day) }
                    else if chart.metric == .models { Text("Model unavailable") }
                }
            }.font(.callout).foregroundStyle(.secondary).lineLimit(1)
                .minimumScaleFactor(0.8).monospacedDigit()
                .help(day.hasMessages ? messageCounts(day.prompts, day.replies) + "\n" + messageHelp : "")
        }.padding(14).frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
            .background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
    }

    var body: some View {
        plot.frame(minHeight: 100)
            // The selected column shows where arrow keys act. Keep keyboard
            // navigation without macOS drawing a second frame around the plot.
            .focusable().focused($focused).focusEffectDisabled()
            .onMoveCommand { direction in
                if direction == .left { step(-1) }
                if direction == .right { step(1) }
            }
        detail
    }
}
