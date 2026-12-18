import Charts
import SwiftUI

// The chart uses day indices. Each calendar date gets the same width even
// across daylight saving changes, and an empty day still has a hit target.
struct DailyCostsView: View {
    let period: Period
    private let days: [DailyCost]
    private let showMonth: () -> Void
    @State private var pinned: Int?
    @State private var hover: Int?

    init(period: Period, showMonth: @escaping () -> Void) {
        self.period = period
        days = period.dailyCosts
        self.showMonth = showMonth
    }

    private var index: Int {
        hover ?? pinned ?? days.lastIndex(where: { $0.requests > 0 || $0.hasEstimate }) ?? 0
    }

    private var historyColor: Color {
        Color(nsColor: .systemTeal)
    }

    private func step(_ delta: Int) {
        pinned = min(max(0, index + delta), days.count - 1)
        hover = nil
    }

    private func metric(_ label: String, _ value: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 23, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine).help(help)
    }

    private var summary: some View {
        let tokens = days.reduce(Int64(0)) { $0 + min(Int64.max - $0, $1.tokens) }
        let mean = period.estimateTotal / Double(days.count)
        return HStack(spacing: 12) {
            metric("Estimated at API rates", period.estimateLabel, help: period.estimateDescription)
            metric("Tokens", compactCount(tokens), help: tokens.formatted() + " input and output tokens")
            if days.count > 1 {
                metric("Daily average", estimateUSD(mean, modeled: period.history != nil),
                       help: "Period estimate divided by all " + String(days.count) + " calendar days.")
            } else {
                metric("Priced requests", compactCount(period.requests), help: period.requests.formatted())
            }
        }
    }

    private func legendItem(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            Text(text)
        }.font(.callout)
    }

    private var legend: some View {
        HStack(spacing: 15) {
            if period.available { legendItem(accent, "Recorded usage") }
            if period.history != nil {
                legendItem(historyColor, "Estimated history")
                    .help("Account tokens without matching requests, priced at your recent average rate.")
            }
            Spacer()
            Text("USD").font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
    }

    private var ticks: [Double] {
        let count = min(days.count, 6)
        return (0..<count).map { (Double($0 * (days.count - 1)) / Double(count - 1)).rounded() }
    }

    private func dayUnderPointer(_ point: CGPoint, in frame: CGRect) -> Int? {
        guard frame.width > 0, frame.contains(point) else { return nil }
        return min(days.count - 1, Int((point.x - frame.minX) * CGFloat(days.count) / frame.width))
    }

    private var chart: some View {
        let peak = days.map(\.total).max() ?? 0
        let selected = index
        return Chart {
            ForEach(days.indices, id: \.self) { i in
                let day = days[i]
                if day.recordedCost > 0 {
                    RectangleMark(xStart: .value("Day", Double(i) - 0.37), xEnd: .value("Day", Double(i) + 0.37),
                                  yStart: .value("USD", 0.0), yEnd: .value("USD", day.recordedCost))
                        .foregroundStyle(accent)
                        .accessibilityLabel(stamp(day.date, calendar: period.calendar) + ", recorded usage")
                        .accessibilityValue(exactUSD(day.recordedCost) + ", " + day.recordedTokens.formatted() + " tokens")
                }
                if day.hasEstimate {
                    RectangleMark(xStart: .value("Day", Double(i) - 0.37), xEnd: .value("Day", Double(i) + 0.37),
                                  yStart: .value("USD", day.recordedCost), yEnd: .value("USD", day.total))
                        .foregroundStyle(historyColor)
                        .accessibilityLabel(stamp(day.date, calendar: period.calendar) + ", estimated history")
                        .accessibilityValue(exactUSD(day.estimatedCost) + ", " + day.estimatedTokens.formatted() + " tokens")
                }
            }
        }
        .chartXScale(domain: -0.5...(Double(days.count) - 0.5), range: .plotDimension(padding: 0))
        .chartYScale(domain: 0...max(0.00001, peak * 1.08))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                AxisGridLine()
                if let cost = value.as(Double.self) {
                    AxisValueLabel {
                        let tick = peak < 0.1 ? cost.formatted(.number.precision(.fractionLength(0...7))) : compactCount(cost)
                        Text("$" + tick).font(.caption).monospacedDigit()
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                if let x = value.as(Double.self), days.indices.contains(Int(x)) {
                    AxisValueLabel(centered: false, anchor: x == 0 ? .topLeading : Int(x) == days.count - 1 ? .topTrailing : .top,
                                   collisionResolution: .greedy,
                                   horizontalSpacing: 5, verticalSpacing: 7) {
                        Text(stamp(days[Int(x)].date, calendar: period.calendar)).font(.caption)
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
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        switch phase {
                        case .active(let point): hover = dayUnderPointer(point, in: frame)
                        case .ended: hover = nil
                        }
                    }.onTapGesture { point in
                        if let i = dayUnderPointer(point, in: frame) { pinned = i }
                    }
                }
            }
        }
        .accessibilityLabel("Estimated daily cost at API rates in USD")
    }

    private func navigation(_ delta: Int, symbol: String, title: String) -> some View {
        Button { step(delta) } label: {
            Image(systemName: symbol).frame(width: 22, height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!days.indices.contains(index + delta))
            .accessibilityLabel(title).help(title)
    }

    private var detail: some View {
        let day = days[index]
        var format = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        format.timeZone = period.calendar.timeZone
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                if days.count > 1 {
                    navigation(-1, symbol: "chevron.left", title: "Previous day")
                }
                Text(day.date.formatted(format)).fontWeight(.semibold)
                if days.count > 1 {
                    navigation(1, symbol: "chevron.right", title: "Next day")
                }
                Spacer()
                if day.requests > 0 || day.hasEstimate {
                    Text(estimateUSD(day.total, modeled: day.hasEstimate))
                        .font(.headline).monospacedDigit().help(exactUSD(day.total, detailed: true))
                }
            }
            if day.requests == 0 && !day.hasEstimate {
                Text("No priced activity for this date.").foregroundStyle(.secondary)
            } else {
                HStack {
                    Text(compactCount(day.tokens) + " tokens").help(day.tokens.formatted() + " tokens")
                    Spacer()
                    if day.requests > 0 {
                        Text(compactCount(day.requests) + (day.requests == 1 ? " priced request" : " priced requests"))
                    }
                }.foregroundStyle(.secondary)
                if period.history != nil {
                    HStack {
                        legendItem(accent, "Recorded " + usd(day.recordedCost))
                        Spacer()
                        legendItem(historyColor, "Estimated history " + estimateUSD(day.estimatedCost, modeled: day.hasEstimate))
                    }
                }
            }
        }.padding(14).background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
    }

    var body: some View {
        if days.isEmpty || !period.hasEstimate {
            ContentUnavailableView {
                Label("No priced activity", systemImage: "chart.bar")
            } description: {
                Text("Choose another date range to see daily costs.")
            } actions: {
                if days.count < 30 { Button("Show last 30 days", action: showMonth) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                summary
                if days.count > 1 {
                    legend
                    chart.frame(minHeight: 108)
                        // The selected day already shows where the arrow keys act.
                        .focusable().focusEffectDisabled()
                        .onMoveCommand { direction in
                            if direction == .left { step(-1) }
                            if direction == .right { step(1) }
                        }
                    detail.frame(minHeight: period.history == nil ? 83 : 105, alignment: .top)
                } else {
                    Divider()
                    Label("Compare daily costs across dates", systemImage: "chart.bar.fill")
                        .font(.headline)
                    Button("Show last 30 days", action: showMonth)
                    Spacer()
                }
            }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 22)
        }
    }
}
