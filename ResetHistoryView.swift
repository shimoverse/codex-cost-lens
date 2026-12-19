import SwiftUI
import Charts

/// The companion owns the journal. This view only consumes the matching
/// account's published snapshot and the app's live weekly balance.
struct ResetHistoryView: View {
    @ObservedObject var meter: Meter
    private typealias Report = ResetHistory.Report

    private enum Section: String, CaseIterable {
        case refills = "Refills", saved = "Saved resets", daily = "Daily log", older = "Older records"
        var file: String {
            switch self {
            case .daily: "Daily.csv"
            case .saved: "Saved resets.csv"
            case .refills, .older: "Changes.csv"
            }
        }
    }
    @State private var section: Section = .refills

    private func stat(_ label: String, _ value: String, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(hint).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ history: ResetHistory, _ now: Date) -> some View {
        let quota = meter.quota(at: now)
        let next = quota.percentage != nil ? meter.account?.weekly?.resets : nil
        let last = history.last
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 18) {
                stat("Weekly balance", quota.percentage.map { $0 + " left" } ?? "Unavailable",
                     meter.account?.available.map { "\($0) saved reset" + ($0 == 1 ? "" : "s") } ?? "Saved balance unknown")
                stat("Next scheduled reset", next.map { stamp($0) } ?? "Awaiting update",
                     next.map { time($0) + " local time" } ?? "Check your connection")
                stat("Last observed reset", last?.dates ?? "None yet",
                     last.map { $0.change + "\n" + $0.window } ?? "Waiting for a refill")
                    .help(last?.help ?? "A scheduled date alone cannot establish a refill.")
            }
            if let report = history.report {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    Text("History estimate").fontWeight(.medium)
                    Text(report.prediction).foregroundStyle(.secondary)
                }.font(.callout).help(report.reason)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }

    private func trend(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Weekly balance").font(.headline)
                Spacer()
                Text("Last 10 days").foregroundStyle(.secondary)
            }
            Chart {
                ForEach(report.trend.indices, id: \.self) { i in
                    let p = report.trend[i]
                    let date = Date(timeIntervalSince1970: p.at)
                    LineMark(x: .value("Time", date), y: .value("Remaining", p.left),
                             series: .value("Period", String(p.segment)))
                        .foregroundStyle(accent).lineStyle(StrokeStyle(lineWidth: 2))
                    if i == 0 || i == report.trend.count-1 || report.trend[i-1].segment != p.segment {
                        PointMark(x: .value("Time", date), y: .value("Remaining", p.left))
                            .foregroundStyle(accent).symbolSize(26)
                    }
                }
            }
            .chartXScale(domain: Date(timeIntervalSince1970: report.trendStart)...Date(timeIntervalSince1970: report.now))
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 50, 100]) { mark in
                    AxisGridLine()
                    if let n = mark.as(Int.self) { AxisValueLabel { Text("\(n)%") } }
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisValueLabel(format: .dateTime.month().day()) } }
            .frame(height: 136)
            .accessibilityLabel("Percentage of weekly allowance remaining over ten days")
        }
    }

    private func row(_ title: String, _ value: String, _ detail: String, early: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).fontWeight(.medium)
                Spacer(minLength: 8)
                Text(value).fontWeight(.semibold).monospacedDigit()
                    .foregroundStyle(early ? Color.green : .primary)
            }
            if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary) }
            Divider().padding(.top, 5)
        }.textSelection(.enabled).accessibilityElement(children: .combine)
    }

    private func eventRows(_ rows: [[String?]]) -> some View {
        ForEach(rows.indices, id: \.self) { i in
            let r = rows[i].map { $0 ?? "" }
            if r.count == 8 {
                let details = ["Scheduled " + r[1], r[5], r[6], r[7]].filter { !$0.isEmpty }
                row(r[2], r[3], details.joined(separator: " · "), early: r[0] == "Early").help("Next deadline " + r[4])
            }
        }
    }

    private func dayRows(_ days: [[String]]) -> some View {
        ForEach(days.indices, id: \.self) { i in
            let r = days[i]
            if r.count == 7 {
                let info = ["Scheduled " + r[2], "Estimate " + r[3], r[4], "Saved " + r[5], r[6]]
                row(r[0], r[1], r[1] == "No readings" ? "" : info.joined(separator: " · "))
            }
        }
    }

    @ViewBuilder private func records(_ report: Report) -> some View {
        switch section {
        case .refills:
            let kinds = ["Early", "Fits schedule", "Timing unclear"]
            let resets = report.events.filter { kinds.contains($0.first.flatMap { $0 } ?? "") }
            let others = report.events.filter { !kinds.contains($0.first.flatMap { $0 } ?? "") }
            Text("\(report.refills) observed · \(report.early) early · \(report.fits) fit the schedule").font(.headline)
            Text("Each range spans the last lower balance and the first higher one. Times in Pacific time.")
                .font(.callout).foregroundStyle(.secondary)
            eventRows(resets)
            if !others.isEmpty {
                DisclosureGroup("Other changes and gaps") { eventRows(others) }
            }
            if !report.alerts.isEmpty {
                DisclosureGroup("Early alert log") {
                    ForEach(report.alerts.indices, id: \.self) { i in
                        let a = report.alerts[i]
                        if a.count == 4 { row(a[0], a[3].capitalized, a[1]) }
                    }
                }
            }
        case .saved:
            Text("Saved resets are available to use later. A grant alone does not refill the weekly balance.")
                .font(.callout).foregroundStyle(.secondary)
            if report.credits.isEmpty && report.deltas.isEmpty { Text("No saved reset activity recorded.") }
            ForEach(report.credits.indices, id: \.self) { i in
                let r = report.credits[i]
                if r.count == 4 { row(r[0], r[2], r[3] + " · Expires " + r[1]) }
            }
            ForEach(report.deltas.indices, id: \.self) { i in
                let r = report.deltas[i]
                if r.count == 3 { row(r[0], r[1], r[2]) }
            }
        case .daily:
            Text("First and last balance each day · Original forecast · Pacific time")
                .font(.callout).foregroundStyle(.secondary)
            dayRows(report.daily)
        case .older:
            Text("Older records on this Mac may belong to other accounts. They are excluded from estimates.")
                .font(.callout).foregroundStyle(.secondary)
            eventRows(report.older)
            DisclosureGroup("Older daily log") { dayRows(report.past) }
        }
    }

    private func reportBody(_ report: Report) -> some View {
        let enabled = ["allowed", "submitted"].contains(report.permission)
        let alerts = report.alertMode == "off" ? "Off" : enabled ? "On" : "Check settings"
        let choices = Section.allCases.filter { $0 != .older || !report.past.isEmpty || !report.older.isEmpty }
        return Group {
            if !report.trend.isEmpty { trend(report) }
            HStack {
                Picker("History", selection: $section) {
                    ForEach(choices, id: \.self) { item in Text(item.rawValue).tag(item) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Button {
                    let url = ResetHistory.folder.appendingPathComponent(section.file)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: { Image(systemName: "folder") }.buttonStyle(.plain)
                    .accessibilityLabel("Show CSV in Finder").help("Show CSV in Finder")
            }
            records(report)
            DisclosureGroup("How estimates and alerts work") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(report.reason)
                    Text("Early reset alerts · " + alerts).fontWeight(.medium)
                    Text("When alerts are on, this Mac checks again before sending a notification. Manage banners in System Settings → Notifications → Cost Lens Alerts.")
                    if report.alertMode == "on" {
                        Text("A public report from GPT Resets may add context. It cannot trigger an alert by itself.")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.secondary).padding(.top, 8)
            }
        }
    }

    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Reset history").font(.title2.weight(.semibold))
                Spacer()
                if let detail = meter.visibleResetHistory(at: now)?.report {
                    Text("Last reading " + detail.updated + " PT").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
            if let history = meter.visibleResetHistory(at: now) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        summary(history, now)
                        if let report = history.report {
                            reportBody(report)
                        } else {
                            Text("Update the local reset history companion to see the full log here.").foregroundStyle(.secondary)
                        }
                    }.padding(.horizontal, 24).padding(.bottom, 24)
                }
            } else if meter.checking || meter.loading {
                ProgressView("Checking account…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No verified reset history", systemImage: LensSymbol.resetHistory,
                    description: Text("Check that weekly checks are on and this account matches the local history."))
            }
        }
    }
}
