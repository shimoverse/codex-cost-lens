import Foundation
@main struct Tests {
    static func main() throws {
        let dir=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let s=Scanner()
        let base=s.scan(root:dir)
        assert(base.files==3 && base.events.count==3 && base.issues==1, "Unexpected fixture results")
        assert(base.weekly?.remaining==75.5)
        if let reading=base.weekly {assert(!reading.valid(at:reading.resets))}
        let w=base.windows(1)
        assert(w[0].requests==2 && w[0].unknown==1)
        assert(abs(w[0].total-((700*8.0+300*0.40+100*40)+(700*2.0+300*0.10+100*10))/1e6)<1e-9,"Cached input or output double counted")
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
        let log=ResetLog(scope:"example",defaults:defaults)
        log.store([time, c.date(byAdding:.day,value:-29,to:time)!,c.date(byAdding:.day,value:-30,to:time)!])
        assert(log.recent(now:time,calendar:c).count==2)
        assert(ResetLog(scope:"different",defaults:defaults).recent(now:time,calendar:c).isEmpty)
        print("PASS • first run, saved plans, dates, prices, account readings, expiry, reset history and account separation")
        print("PASS • weekly readings, expiry, archives, deduplication, rolling refresh, unsupported models, corruption, cache, long context, cycle dates, empty state")
    }
}
