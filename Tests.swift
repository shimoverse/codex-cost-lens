import Foundation
import CoreText

private func testDisplayNumbers() {
    let examples: [(Int64, String)] = [
        (0, "0"), (999, "999"), (1_000, "1K"), (1_500, "1.5K"), (100_000, "100K"),
        (999_999, "1M"), (1_000_000, "1M"), (12_345_600, "12.35M"),
        (1_000_000_000, "1B"), (4_812_000_000, "4.81B")
    ]
    for (value, expected) in examples {
        precondition(compactCount(value) == expected && compactCount(Double(value)) == expected)
    }
    precondition(usd(1_000) == "$1,000.00" && usd(100) == "$100.00")
    precondition(usd(1_234.56) == "$1,234.56" && usd(1_234.5678, detailed: true) == "$1,234.5678")
    precondition(usd(1_234_567.89) == "$1,234,567.89" && usd(1_000_000_000) == "$1,000,000,000.00")
    precondition(estimateUSD(4_507.20, modeled: true) == "≈$4,507.20")
    precondition(estimateUSD(10.25, modeled: true) == "≈$10.25")
    precondition(usd(2.75) == "$2.75" && usd(0.003) == "<$0.01" && usd(0.003, detailed: true) == "$0.003")
    print("PASS • compact counts, full dollar amounts and sub-cent prices")
}

private func testSinglePanelNavigation() {
    var path = PanelNavigation(selected: .today)
    for page in [PanelNavigation.Page.plan, .sync, .activity, .pricing, .comparison, .privacy, .work] {
        path.open(page)
        path.open(page)
        precondition(path.page == page)
        path.back()
        precondition(path.page == .overview && path.selected == .today)
    }
    path.open(.work)
    path.work.expanded = true
    path.work.query = "folder"
    path.work.scrollID = "first"
    path.work.openProject("third")
    precondition(path.work.query.isEmpty && path.work.scrollID == nil)
    path.work.recent = true
    path.work.query = "private search"
    path.escape()
    precondition(path.work.query.isEmpty && path.work.projectID == "third")
    path.escape()
    precondition(path.page == .work && path.work.projectID == nil && !path.work.recent)
    precondition(path.work.query == "folder" && path.work.expanded)
    precondition(path.work.returnFocus == "third" && path.work.scrollID == "first")
    path.work.switchTab(.chats)
    precondition(path.work.query.isEmpty && path.work.scrollID == nil && path.work.returnFocus == nil)
    path.back()
    precondition(path.page == .overview && path.selected == .today && path.work == WorkNavigation())
    path.open(.sync)
    path.open(.plan)
    path.back()
    precondition(path.page == .sync)
    path.open(.plan)
    path.finishPlan()
    precondition(path.page == .sync)
    path.back()
    precondition(path.page == .overview && path.selected == .today)

    var welcome = PanelNavigation(.welcome)
    welcome.open(.plan)
    welcome.back()
    precondition(welcome.page == .welcome)
    welcome.open(.plan)
    welcome.finishPlan()
    precondition(welcome.page == .overview)
    for left in [-1512.0, 0, 1512] {
        let area = CGRect(x: left, y: 42, width: 1512, height: 700)
        for x in [left + 10, left + 600, left + 1460] {
            let item = CGRect(x: x, y: area.maxY, width: 70, height: 33)
            let small = PanelNavigation.frame(height: 320, width: 404, area: area, anchor: item)
            let tall = PanelNavigation.frame(height: 1100, width: 404, area: area, anchor: item)
            precondition(area.contains(small) && area.contains(tall))
            precondition(small.maxY == tall.maxY && small.minX == tall.minX)
        }
    }
    print("PASS • single panel navigation, Back, first run, nested sync, date selection and display bounds")
}

private func testMenuPeriods() {
    let plan = Plan(day: 1, price: 20)!
    precondition(MenuPeriod.choices(plan: nil) == [.today, .rolling])
    precondition(MenuPeriod.choices(plan: plan) == [.current, .today, .rolling])
    precondition(MenuPeriod.selection(nil, plan: nil) == .rolling)
    precondition(MenuPeriod.selection(nil, plan: plan) == .current)
    precondition(MenuPeriod.selection(.previous, plan: nil) == .rolling)
    precondition(MenuPeriod.selection(.today, plan: nil) == .today)
    precondition(MenuPeriod.past.map(\.rawValue) == [1, 2, 3])
    for option in MenuPeriod.past + [.current] {
        precondition(option.isCycle && MenuPeriod.selection(option, plan: plan) == option)
    }
    precondition(!MenuPeriod.rolling.isCycle && !MenuPeriod.today.isCycle)
    // June has 30 days. Equal dates must not turn the rolling window into a fee comparison.
    var calendar = Calendar.billing
    calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
    let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 30))!
    let windows = Snapshot(date: now).windows(plan.day, calendar: calendar)
    let rolling = windows[MenuPeriod.rolling.rawValue]
    let current = windows[MenuPeriod.current.rawValue]
    precondition(rolling.dayCount == 30 && range(rolling) == range(current))
    let today = windows[MenuPeriod.today.rawValue]
    precondition(today.dayCount == 1 && range(today) == stamp(now, calendar: calendar))
    let short = Snapshot(date: current.from).windows(31, calendar: calendar)[MenuPeriod.threeBack.rawValue]
    precondition(short.dayCount == 31 && calendar.component(.day, from: short.from) == 28)
    print("PASS • menu defaults, previous cycles, single-day labels and fee comparison boundaries")
}

private func testMeasuredDates() {
    var cal = Calendar.billing
    cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    func date(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }
    func event(_ date: Date, _ input: Int) -> Event {
        let counts = Counts(input_tokens: input, cached_input_tokens: 0, cache_write_input_tokens: 0,
                            output_tokens: 0, total_tokens: input)
        return Event(date: date, model: "gpt-6.2-sol", counts: counts, cumulative: input)
    }
    let now = date(6, 7, 12)
    let snapshot = Snapshot(events: [event(date(5, 8, 23), 50000), event(date(5, 9), 125000),
                                     event(date(5, 18), 100000), event(now, 100000),
                                     event(date(6, 7, 13), 50000)], date: now)
    let measured = snapshot.windows(18, calendar: cal, throughToday: true)
    let cycle = measured[0], rolling = measured[4]
    precondition(cycle.from == date(5, 18) && cycle.lastDay == date(6, 7) && cycle.dayCount == 21)
    precondition(snapshot.windows(18, calendar: cal)[0].to == date(6, 18))
    precondition(rolling.from == date(5, 9) && rolling.dayCount == 30 && rolling.to == cycle.to)
    precondition(cycle.requests == 2 && rolling.requests == 3 && measured[1].requests == 2)
    precondition(rollingDetail(rolling, comparedTo: cycle) == "Includes $0.25 before " + stamp(cycle.from, calendar: cal))
    precondition(rollingDetail(rolling, comparedTo: rolling) == "Same dates as this cycle")
    var rounded = rolling, other = cycle
    rounded.total = 1400.16
    other.total = 1400
    precondition(rounded.estimateLabel == "$1,400.16" && other.estimateLabel == "$1,400.00")
    precondition(rounded.estimateDescription == "$1,400.16\nBest-effort estimate for informational purposes only.")
    precondition(Period(from: cycle.from, to: cycle.to).estimateDescription == "No estimate")
    precondition(rollingDetail(rounded, comparedTo: other)?.contains("$0.16") == true)
    other.requests = rounded.requests
    precondition(rollingDetail(rounded, comparedTo: other) == "Same priced requests as this cycle")
    let longer = Snapshot(events: [event(date(12, 1), 100000), event(date(12, 2), 50000)],
                          date: date(12, 31)).windows(1, calendar: cal, throughToday: true)
    precondition(rollingDetail(longer[4], comparedTo: longer[0])?.hasPrefix("Excludes $0.20") == true)
    cal.timeZone = TimeZone(identifier: "America/Santiago")!
    let dst = Snapshot(date: date(9, 6, 12)).windows(6, calendar: cal, throughToday: true)
    precondition(dst[0].dayCount == 1 && dst[0].lastDay == dst[0].from)
    precondition(dst[4].from == date(8, 8) && dst[4].to == date(9, 7) && dst[4].dayCount == 30)
    print("PASS • elapsed dates, sparse records, cent differences, 31-day cycles and midnight DST")
}

private func testInvoices(_ directory: URL, _ calendar: Calendar) throws {
    func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }
    let now = date(2027, 1, 6)
    let invoice = "Invoice\nDate of issue January 1, 2027\nChatGPT Pro Subscription\nDec 18, 2026 – Jan 18, 2027"
    func day(_ text: String, at time: Date? = nil) -> Int? {
        Invoice.renewalDay(in: text, now: time ?? now, calendar: calendar)
    }
    assert(day(invoice) == 18)
    assert(day("ChatGPT Plus\nDec 18 – Jan 18, 2027") == 18)
    assert(day("ChatGPT Go   18 December 2026 to 18 January 2027") == 18)
    assert(day("ChatGPT Pro\n2026-12-18 - 2027-01-18") == 18)
    assert(day("ChatGPT Plus Jan 31 – Feb 28, 2027", at: date(2027, 2, 4)) == 31)
    assert(day("ChatGPT Plus Feb 29 – Mar 31, 2028", at: date(2028, 2, 29)) == 31)
    assert(day("ChatGPT Plus Jan 29 – Feb 28, 2027", at: date(2027, 1, 30)) == 29)
    assert(day("ChatGPT Plus Apr 30 – May 30, 2027", at: date(2027, 5, 1)) == 30)
    assert(day(invoice, at: date(2026, 12, 18)) == 18)
    assert(day(invoice, at: date(2026, 12, 17)) == nil)
    assert(day(invoice, at: date(2027, 1, 18)) == nil)
    for invalid in [
        "ChatGPT Pro\nDate paid January 6, 2027",
        "ChatGPT Pro 12/11/2026 - 01/11/2027",
        "ChatGPT Pro Dec 6, 2026 – Jan 18, 2027",
        "ChatGPT Pro Dec 18, 2026 – Dec 18, 2027",
        "ChatGPT Pro Dec 32 – Jan 32, 2027",
        "ChatGPT Pro Jan 1 – Jan 31, 2027",
        "API credits Dec 18, 2026 – Jan 18, 2027",
        invoice + "\nDec 19 – Jan 19, 2027",
        invoice + " Prorated", invoice + " Refund", invoice + " Trial", invoice + " Annual",
        invoice + " Canceled", invoice + " Usage reset", invoice + " Extra credits"
    ] {
        assert(day(invalid) == nil, "Accepted an ambiguous or unrelated invoice")
    }

    // Exercise PDF extraction with an actual PDF built from synthetic text.
    let file = directory.appendingPathComponent("sample.pdf")
    var box = CGRect(x: 0, y: 0, width: 600, height: 400)
    let pdf = CGContext(file as CFURL, mediaBox: &box, nil)!
    pdf.beginPDFPage(nil)
    let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
    for (n, line) in invoice.components(separatedBy: "\n").enumerated() {
        let text = NSAttributedString(string: line, attributes: [.init(kCTFontAttributeName as String): font])
        pdf.textPosition = CGPoint(x: 20, y: 350 - n * 22)
        CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
    }
    pdf.endPDFPage()
    pdf.closePDF()
    assert(Invoice.renewalDay(in: file, now: now, calendar: calendar) == 18)
    assert(Invoice.renewalDay(in: directory, now: now, calendar: calendar) == nil)
    print("PASS • invoice PDF, current monthly periods, short months, stale and ambiguous dates")
}

@main struct Tests {
    @MainActor static func main() async throws {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        try await testLinks(dir)
        try testQuota()
        try await cloudAuthTests()
        try await cloudSyncTests()
        productAnalyticsTests()
        testDisplayNumbers()
        testSinglePanelNavigation()
        testMenuPeriods()
        testMeasuredDates()
        try testPricing()
        try usageCoreTests(dir)
        try comparisonTests()
        try chatExportTests(dir)
        try testActivity()
        try testHistoryEstimate()
        try testPairing()
        try testHermes(dir)
        try testSyncData(dir)
        try testChatMetadata(dir)
        try testWorkSync()
        let s=Scanner()
        let base=s.scan(root:dir)
        assert(base.files==3 && base.events.count==3 && base.issues==1, "Unexpected fixture results")
        assert(base.weekly?.remaining==75.5)
        if let reading=base.weekly {assert(!reading.valid(at:reading.resets))}
        let w=base.windows(1)
        assert(w[0].requests==2 && w[0].unknown==1)
        // Each fixture has 700 regular, 300 cached and 100 output tokens.
        let astra: Double = 0.00972  // (5600 + 120 + 4000) / 1M
        let sol: Double = 0.00243    // (1400 + 30 + 1000) / 1M
        assert(abs(w[0].total - (astra + sol)) < 1e-9, "Cached input or output double counted")
        assert(s.scan(root:dir).events==base.events)
        let nextFile=dir.appendingPathComponent("next")
        try FileManager.default.copyItem(at:nextFile,to:dir.appendingPathComponent("sessions/rollout-new.jsonl"))
        assert(s.scan(root:dir).events.count==4)
        assert(s.scan(root:dir).weekly?.remaining==67)
        let long=Counts(input_tokens:300000,cached_input_tokens:100000,cache_write_input_tokens:10000,output_tokens:3000,total_tokens:303000)
        assert(abs(long.estimate("gpt-6.3-astra")! - 3.50)<1e-9)
        let short=Counts(input_tokens:272000,cached_input_tokens:0,cache_write_input_tokens:0,output_tokens:0,total_tokens:272000)
        assert(abs(short.estimate("gpt-6.2-sol")! - 0.544)<1e-9)
        assert(short.estimate("unsupported")==nil)
        var c=Calendar(identifier:.gregorian)
        c.timeZone=TimeZone(identifier:"America/Los_Angeles")!
        try testInvoices(dir, c)
        let time=c.date(from:DateComponents(year:2026,month:3,day:15))!
        let windows=Snapshot(date:time).windows(31,calendar:c)
        assert(c.component(.day,from:windows[0].from)==28 && c.component(.month,from:windows[0].from)==2)
        assert(c.component(.day,from:windows[0].to)==31 && windows[0].from==windows[1].to)
        assert(c.dateComponents([.day],from:windows[4].from,to:windows[4].to).day==30)
        let empty=Snapshot().windows(1)
        assert(empty.count==6 && !empty[0].available)
        let suite="CostLensTests."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        assert(Plan.load(defaults)==nil)
        assert(Plan(day:0,price:20)==nil && Plan(day:32,price:20)==nil)
        assert(Plan(day:10,price:0)==nil && Plan.parseFee("3.141")==nil)
        assert(Plan.parseFee("20,99")==20.99 && Plan.parseFee("1e4")==nil)
        let plan=Plan(day:18,price:19.99)!
        plan.save(defaults)
        assert(Plan.load(defaults)==plan)
        let sampleDate=c.date(from:DateComponents(year:2028,month:2,day:29,hour:12))!
        let period=Snapshot(date:sampleDate).windows(31,calendar:c)[0]
        assert(period.from==c.startOfDay(for:sampleDate))
        assert(c.component(.day,from:period.to)==31)
        let bill=c.date(from:DateComponents(year:2026,month:12,day:18))!
        let items=[-1,0,1].map { Event(date:bill.addingTimeInterval(Double($0)),model:"gpt-6.2-sol",counts:short,cumulative:$0+10) }
        let cycle=Snapshot(events:items,date:bill).windows(18,calendar:c)
        assert(cycle[0].requests==1 && cycle[1].requests==1 && cycle[4].requests==2)
        let next=Int(time.timeIntervalSince1970)+10000
        let payload="""
        {"accountId":"example","rateLimits":{"primary":{"usedPercent":88,"windowDurationMins":10080,"resetsAt":\(next)}},
         "rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"windowDurationMins":300,"usedPercent":19,"resetsAt":\(next)},
           "secondary":{"usedPercent":46,"windowDurationMins":10080,"resetsAt":\(next)}}},
         "rateLimitResetCredits":{"availableCount":4,"credits":[{"status":"available","expiresAt":\(next)},{"status":"redeemed","expiresAt":\(next-100)}]}}
        """
        let status=try AccountStatus.parse(Data(payload.utf8),now:time)
        assert(status.weekly?.remaining==54 && status.available==4)
        assert(status.nextExpiry==Date(timeIntervalSince1970:TimeInterval(next)))
        assert(status.fresh(time) && !status.fresh(time.addingTimeInterval(300)))
        assert(status.scope != "example" && status.scope?.count==64)
        let zero=try AccountStatus.parse(Data(#"{"rateLimitResetCredits":{"availableCount":0}}"#.utf8))
        assert(zero.available==0 && zero.weekly==nil)
        assert((try? AccountStatus.parse(Data("{}".utf8)))==nil)
        let balanceOnly = try AccountStatus.parse(Data(#"{"rateLimitResetCredits":{"availableCount":2}}"#.utf8))
        assert(balanceOnly.available == 2 && balanceOnly.nextExpiry == nil)
        let mixed = """
        {"rateLimitResetCredits":{"availableCount":2,"credits":[
            {"status":"available","expiresAt":\(next+600)},
            {"status":"available","expiresAt":\(next)},
            {"status":"available","expiresAt":\(next-11000)},
            {"status":"redeemed","expiresAt":\(next-60)}]}}
        """
        let upcoming = try AccountStatus.parse(Data(mixed.utf8), now: time)
        assert(upcoming.available == 2 && upcoming.nextExpiry == status.nextExpiry)
        print("PASS • first run, saved plans, dates, prices, automatic reset balances and earliest valid expiry")
        print("PASS • weekly readings, expiry, archives, deduplication, rolling refresh, unsupported models, corruption, cache, long context, cycle dates, empty state")
    }
}
