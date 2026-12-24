import SwiftUI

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
    private enum SavedSection { case available, history }
    @State private var section: Section = .refills
    @State private var savedSection: SavedSection = .available

    init(meter: Meter) { self.meter = meter }

    #if RENDER
    init(meter: Meter, showSavedHistory: Bool) {
        self.meter = meter
        _section = State(initialValue: .saved)
        _savedSection = State(initialValue: showSavedHistory ? .history : .available)
    }
    #endif

    @Environment(\.colorScheme) private var scheme
    private var refillColor: Color {
        scheme == .dark ? Color(red: 0.34, green: 0.87, blue: 0.75) : Color(red: 0.00, green: 0.43, blue: 0.36)
    }

    private func day(_ date: Date, weekday: Bool = true) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if weekday { style = style.weekday(.abbreviated) }
        style.timeZone = ResetHistory.calendar.timeZone
        return date.formatted(style)
    }

    private func clock(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = ResetHistory.calendar.timeZone
        return date.formatted(style)
    }

    private func dateCard(_ title: String, icon: String, value: String, detail: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(color)
            Text(value).font(.system(size: 23, weight: .semibold)).monospacedDigit()
                .lineLimit(2).minimumScaleFactor(0.8)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 16).padding(.vertical, 13)
        .background(color.opacity(scheme == .dark ? 0.12 : 0.075), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func prediction(_ history: ResetHistory, _ now: Date, _ scheduled: Date?) -> (String, String) {
        guard let possible = history.nextPossible(at: now, scheduled: scheduled) else {
            if let report = history.report, report.outlook == nil, let scheduled,
               abs((report.due ?? 0) - scheduled.timeIntervalSince1970) < 600,
               report.prediction != "Still learning", !report.reason.contains("has passed") {
                return (report.prediction, "Estimate from past refills")
            }
            return ("No estimate yet", scheduled == nil ? "Waiting for a weekly reading" : "Waiting for more history")
        }
        let start = Date(timeIntervalSince1970: possible.start)
        let end = Date(timeIntervalSince1970: possible.end)
        if possible.source == .previous {
            return (day(start), clock(start) + " · Earlier date, unconfirmed")
        }
        let sameDay = ResetHistory.calendar.isDate(start, inSameDayAs: end)
        let date = sameDay ? day(start) : day(start, weekday: false) + " – " + day(end, weekday: false)
        let window = sameDay ? clock(start) + " – " + clock(end) + " · " : ""
        return (date, window + (possible.source == .personal ? "Past refills" : "Weekly estimate"))
    }

    private func summary(_ history: ResetHistory, _ now: Date) -> some View {
        let quota = meter.quota(at: now)
        let next = quota.percentage != nil ? meter.account?.weekly?.resets : nil
        let possible = prediction(history, now, next)
        let last = history.last
        let saved = meter.account?.available.map { "\($0) saved reset" + ($0 == 1 ? "" : "s") }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                dateCard("Next possible reset", icon: "clock.badge.questionmark",
                         value: possible.0, detail: possible.1, color: accent)
                dateCard("Next scheduled reset", icon: "calendar.badge.checkmark",
                         value: next.map { day($0) } ?? "Awaiting update",
                         detail: next.map { clock($0) + " · Scheduled by ChatGPT" } ?? "Waiting for a weekly reading",
                         color: refillColor)
            }.fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Weekly balance").foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline) {
                        Text(quota.percentage.map { $0 + " left" } ?? "Unavailable").font(.title3.bold())
                        if section != .saved, let saved { Text(saved).font(.callout).foregroundStyle(.secondary) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                    .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Last observed reset").foregroundStyle(.secondary)
                    if let last {
                        let start = Date(timeIntervalSince1970: last.before)
                        let end = Date(timeIntervalSince1970: last.after)
                        let dates = ResetHistory.calendar.isDate(start, inSameDayAs: end)
                            ? day(start) : day(start, weekday: false) + " – " + day(end, weekday: false)
                        HStack(alignment: .firstTextBaseline) {
                            Text(dates).font(.title3.bold())
                            Text(last.change).font(.callout.weight(.semibold)).foregroundStyle(refillColor)
                        }
                    } else { Text("None yet").font(.title3.bold()) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(last?.accessibility ?? "No observed resets yet")
                    .help(last?.help ?? "Waiting for a refill")
            }.monospacedDigit()
        }
    }

    private func balanceBar(_ item: ResetHistory.BalanceDay, today: Bool) -> some View {
        let label = day(item.date, weekday: false)
        let color = item.refill ? refillColor : accent
        let percent = item.left.map { QuotaDisplay.number(remaining: $0) + "%" }
        let detail = [day(item.date), item.reading.map { clock($0) + " PT" },
                      percent.map { $0 + " left" } ?? "No reading", item.refill ? "Refill observed" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(spacing: 5) {
            HStack(spacing: 1) {
                if item.refill { Image(systemName: "arrow.up").font(.caption.bold()) }
                Text(percent ?? "—").monospacedDigit()
            }.font(.callout.weight(.semibold)).foregroundStyle(item.refill ? color : .primary)
                .lineLimit(1).minimumScaleFactor(0.72)
            ZStack(alignment: .bottom) {
                if let value = item.left {
                    RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.10))
                    RoundedRectangle(cornerRadius: 4).fill(color)
                        .frame(height: CGFloat(value) * 0.76)
                } else {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary.opacity(0.35),
                                                                    style: StrokeStyle(dash: [3, 3]))
                }
            }.frame(maxWidth: 32).frame(height: 76)
            Text(today ? "Today" : label).font(.caption.weight(today ? .semibold : .regular))
                .foregroundStyle(today ? Color.primary : .secondary).lineLimit(1).minimumScaleFactor(0.82)
        }.frame(maxWidth: .infinity).contentShape(Rectangle())
            .help(detail).accessibilityElement(children: .ignore).accessibilityLabel(detail)
    }

    private func trend(_ report: Report, _ now: Date) -> some View {
        let live = meter.quota(at: now).percentage == nil ? nil : meter.account?.weekly
        let days = report.balanceDays(at: now, live: live)
        return VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack {
                Text("Weekly balance left").font(.headline)
                Text("Last reading each day").foregroundStyle(.secondary)
                Spacer()
                if days.contains(where: { $0.refill }) {
                    Label("Refill", systemImage: "arrow.up").foregroundStyle(refillColor)
                }
                if days.contains(where: { $0.left == nil }) {
                    Text("— No reading").foregroundStyle(.secondary)
                }
            }.font(.callout)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(days.indices, id: \.self) { i in
                    balanceBar(days[i], today: i == days.count - 1)
                }
            }.accessibilityElement(children: .contain)
                .accessibilityLabel("Weekly allowance left at the last reading each day")
        }
    }

    private func row(_ title: String, _ value: String, _ detail: String, early: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).fontWeight(.medium)
                if !value.isEmpty {
                    Spacer(minLength: 8)
                    Text(value).fontWeight(.semibold).monospacedDigit()
                        .foregroundStyle(early ? refillColor : .primary)
                }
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

    private func savedDate(_ epoch: Double) -> String {
        let date = Date(timeIntervalSince1970: epoch)
        var style = Date.FormatStyle.dateTime.year().month(.abbreviated).day().hour().minute()
        style.timeZone = ResetHistory.calendar.timeZone
        return date.formatted(style) + " PT"
    }

    @ViewBuilder private func availableResets(_ account: AccountStatus, at now: Date) -> some View {
        if let count = account.available {
            if count == 0 {
                Text("No saved resets to use.").foregroundStyle(.secondary)
            } else {
                let grants = account.grants.filter { grant in
                    grant.status == "available" && (grant.expiresAt.map { $0 > now.timeIntervalSince1970 } ?? true)
                }
                ForEach(grants, id: \.key) { grant in
                    let received = grant.grantedAt.map { "Received " + savedDate($0) } ?? "Saved reset"
                    let expiry = grant.expiresAt.map { "Expires " + savedDate($0) } ?? ""
                    row(received, "", expiry)
                }
                if grants.count < count {
                    Text(grants.isEmpty ? "ChatGPT only shared the count." : "ChatGPT only shared details for some resets.")
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text("Saved reset count unavailable.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func savedHistory(_ report: Report) -> some View {
        HStack {
            Text("Recorded activity").font(.headline)
            Spacer()
            ExternalLink("View in ChatGPT", destination: URL(string: "https://chatgpt.com/settings/usage")!)
                .font(.callout.weight(.medium)).foregroundStyle(accent)
        }
        if let activity = report.savedActivity {
            if activity.isEmpty {
                Text("No saved reset activity recorded.").foregroundStyle(.secondary)
            }
            ForEach(activity.indices, id: \.self) { i in
                let event = activity[i]
                if event.count == 3 { row(event[0], event[1], event[2]) }
            }
        } else {
            if report.credits.isEmpty && report.deltas.isEmpty {
                Text("No saved reset activity recorded.").foregroundStyle(.secondary)
            }
            ForEach(report.credits.indices, id: \.self) { i in
                let grant = report.credits[i]
                if grant.count == 4 {
                    let details = [grant[3], grant[1] == "—" ? nil : "Scheduled expiry " + grant[1]].compactMap { $0 }
                    row(grant[2], grant[0], details.joined(separator: " · "))
                }
            }
            ForEach(report.deltas.indices, id: \.self) { i in
                let change = report.deltas[i]
                if change.count == 3 { row(change[2], change[0], change[1] + " available") }
            }
        }
    }

    @ViewBuilder private func savedResets(_ report: Report, at now: Date) -> some View {
        if let account = meter.account, account.fresh(now) {
            HStack {
                Picker("Saved resets", selection: $savedSection) {
                    Text(account.available.map { "Available \($0.formatted())" } ?? "Available").tag(SavedSection.available)
                    Text("History").tag(SavedSection.history)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if savedSection == .available {
                    Text("Checked " + clock(account.checked) + " PT").font(.callout).foregroundStyle(.secondary)
                }
            }
            switch savedSection {
            case .available: availableResets(account, at: now)
            case .history: savedHistory(report)
            }
        }
    }

    @ViewBuilder private func records(_ report: Report, at now: Date) -> some View {
        switch section {
        case .refills:
            let kinds = ["Early", "Fits schedule", "Timing unclear"]
            let resets = report.events.filter { kinds.contains($0.first.flatMap { $0 } ?? "") }
            let others = report.events.filter { !kinds.contains($0.first.flatMap { $0 } ?? "") }
            Text("\(report.refills) observed · \(report.early) early · \(report.fits) fit the schedule").font(.headline)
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
            savedResets(report, at: now)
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

    private func reportBody(_ report: Report, _ now: Date) -> some View {
        let enabled = ["allowed", "submitted"].contains(report.permission)
        let alerts = report.alertMode == "off" ? "Off" : enabled ? "On" : "Check settings"
        let choices = Section.allCases.filter { $0 != .older || !report.past.isEmpty || !report.older.isEmpty }
        return Group {
            if !report.trend.isEmpty || meter.quota(at: now).percentage != nil { trend(report, now) }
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
            records(report, at: now)
            DisclosureGroup("How estimates and alerts work") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("After an early refill, the previous date from ChatGPT stays visible until it passes. Another refill on that date is uncertain.")
                    Text("History estimate · " + report.prediction).fontWeight(.medium)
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
        let now = meter.dashboardNow
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Reset history").font(.title2.weight(.semibold))
                Spacer()
                if let detail = meter.visibleResetHistory(at: now)?.report {
                    Text("Pacific time · Last logged " + detail.updated).font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
            if let history = meter.visibleResetHistory(at: now) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        summary(history, now)
                        if let report = history.report {
                            reportBody(report, now)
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
