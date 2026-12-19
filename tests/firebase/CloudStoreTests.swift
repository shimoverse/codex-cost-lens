import Foundation

@main struct CloudStoreTests {
    static let project = "demo-cost-lens"
    static let emulator = URL(string: "http://127.0.0.1:19110")!
    static let scope = syncScope("synthetic-owner", "primary")!
    static let zone = "America/Los_Angeles"
    static let now = Date().addingTimeInterval(-10)

    struct User: Decodable {
        let localId, idToken: String
    }

    static func signIn(_ name: String) async throws -> User {
        let url = URL(string: "http://127.0.0.1:19109/identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=demo")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let stub = #"{"sub":"\#(name)","email":"\#(name)@example.invalid","email_verified":true}"#
        var body = URLComponents()
        body.queryItems = [URLQueryItem(name: "providerId", value: "google.com"), URLQueryItem(name: "id_token", value: stub)]
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "requestUri": "http://localhost", "postBody": body.percentEncodedQuery!, "returnSecureToken": true
        ])
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(User.self, from: data)
    }

    static func event(_ i: Int) -> Event {
        let counts = Counts(input_tokens: 1000, cached_input_tokens: 0, cache_write_input_tokens: 0,
                            output_tokens: 100, total_tokens: 1100)
        return Event(date: now.addingTimeInterval(-Double(i)), model: "gpt-6.3-astra",
                     counts: counts, cumulative: 0, identity: digest("test-\(i)"), owner: scope,
                     effort: .high, reasoningTokens: 10, speed: i == 2 ? .fast : .standard)
    }

    static func denied(_ expected: CloudStore.Failure, _ operation: () async throws -> Void) async throws {
        do {
            try await operation()
            preconditionFailure("Unexpected success")
        } catch let failure as CloudStore.Failure {
            precondition(failure == expected, "Expected \(expected), got \(failure)")
        }
    }

    static func root(_ owner: User) -> URL {
        let prefix = "v1/projects/\(project)/databases/(default)/documents/users/\(owner.localId)/spaces"
        let path = prefix + "/" + digest(owner.localId + ":" + scope)
        return emulator.appendingPathComponent(path)
    }

    static func readIndex(_ owner: User) async throws -> String {
        var request = URLRequest(url: root(owner))
        request.setValue("Bearer \(owner.idToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        precondition((response as? HTTPURLResponse)?.statusCode == 200)
        let result = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return result["updateTime"] as! String
    }

    static func rules(_ owner: User, other: User, epoch: UUID) async throws {
        let url = root(owner).appendingPathComponent("parts/" + digest("synthetic-record"))
        let valid = ["generation": ["stringValue": epoch.uuidString], "payload": ["bytesValue": "AQ=="]]
        func reject(_ method: String, _ user: User?, _ fields: [String: [String: String]]? = nil) async throws {
            var request = URLRequest(url: url)
            request.httpMethod = method
            if let user { request.setValue("Bearer \(user.idToken)", forHTTPHeaderField: "Authorization") }
            if let fields {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": fields])
            }
            let (_, response) = try await URLSession.shared.data(for: request)
            precondition((response as? HTTPURLResponse)?.statusCode == 403)
        }
        try await reject("GET", nil)
        try await reject("PATCH", other, valid)
        try await reject("DELETE", other)
        var extended = valid
        extended["prompt"] = ["stringValue": "not-an-allowed-field"]
        try await reject("PATCH", owner, extended)
        var wrong = valid
        wrong["generation"] = ["stringValue": UUID().uuidString]
        try await reject("PATCH", owner, wrong)
        var oversized = valid
        oversized["payload"] = ["bytesValue": Data(count: 393217).base64EncodedString()]
        try await reject("PATCH", owner, oversized)
        print("PASS • direct rules rejected anonymous and cross-user access, unknown fields, stale epochs and oversized data")
    }

    static func main() async throws {
        // Keep completed scenarios visible if a later asynchronous test fails on CI.
        setbuf(stdout, nil)
        let env = ProcessInfo.processInfo.environment
        precondition(env["GCLOUD_PROJECT"] == project)
        precondition(env["FIREBASE_AUTH_EMULATOR_HOST"] == "127.0.0.1:19109")
        precondition(env["FIRESTORE_EMULATOR_HOST"] == "127.0.0.1:19110")
        let first = try await signIn("a"), next = try await signIn("a"), other = try await signIn("b")
        precondition(first.localId == next.localId && first.localId != other.localId)
        let deviceA = UUID(), deviceB = UUID()
        func client(_ device: UUID, space: String = scope, epoch: UUID? = nil) -> CloudStore {
            CloudStore(projectID: project, uid: first.localId, scope: space, device: device,
                       emulator: emulator, generation: epoch)
        }
        let a = client(deviceA), b = client(deviceB)
        let plan = Plan(day: 18, price: 20)!
        var excluded = event(5), hermes = event(6)
        excluded.owner = syncScope("synthetic-owner", "different")
        hermes.hermes = true
        let search = ToolEvent(date: now, kind: .search, identity: digest("example-search"), owner: scope)
        let label = ChatLabel(id: "local-thread", projectID: "local-folder", projectName: "Local", title: "Sample")
        let laptop = Snapshot(events: [event(1), event(2), excluded, hermes], date: now, tools: [search],
                              chatLabels: [event(1).billingKey: label, event(2).billingKey: label])
        let mini = Snapshot(events: [event(1), event(3)], date: now, tools: [search])
        let initial = try await a.sync(token: first.idToken, local: laptop, plan: plan, zone: zone)
        precondition(initial.devices == 1 && initial.plan == plan && initial.snapshot.events.count == 2)
        precondition(initial.snapshot.chatLabels.count == 2)
        try await rules(first, other: other, epoch: initial.generation)
        let unchanged = try await readIndex(first)
        var rescan = laptop
        rescan.chatLabels.removeAll()
        rescan.date = now.addingTimeInterval(1)
        rescan.events.reverse()
        _ = try await a.sync(token: first.idToken, local: rescan, plan: plan, zone: zone)
        let afterRescan = try await readIndex(first)
        precondition(unchanged == afterRescan)
        print("PASS • a fresh scan in a different order did not rewrite unchanged data")
        let peer = try await b.sync(token: next.idToken, local: mini, plan: Plan(day: 5, price: 99), zone: "UTC")
        precondition(peer.devices == 2 && peer.zone == zone && peer.plan == plan)
        let bill = peer.snapshot.windows(plan.day)[MenuPeriod.rolling.rawValue]
        precondition(peer.snapshot.chatLabels.isEmpty && bill.work.chats.isEmpty)
        precondition(bill.requests == 3 && bill.confirmedFast == 1 && bill.searchCount == 1)
        precondition(abs(bill.total - 0.048) < 1e-8 && bill.efforts[.high]?.requests == 3)
        print("PASS • two Macs, deduplicated Fast, effort and tool receipts, shared billing plan")
        try await denied(.authorization) {
            _ = try await a.sync(token: other.idToken, local: laptop, plan: plan, zone: zone)
        }
        try await denied(.authorization) { try await a.delete(token: other.idToken) }
        let alternate = client(deviceA, space: syncScope("synthetic-owner", "different")!)
        let empty = try await alternate.sync(token: first.idToken, local: mini, plan: nil, zone: "UTC")
        precondition(empty.devices == 1 && empty.plan == nil && empty.snapshot.events.isEmpty)
        print("PASS • isolated workspaces, denied foreign owner read and deletion")
        let changed = Plan(day: 20, price: 25)!
        let edited = try await b.sync(token: next.idToken, local: mini, plan: changed, zone: "UTC", editPlan: true)
        let current = try await a.sync(token: first.idToken, local: laptop, plan: plan, zone: zone, includeHermes: true)
        precondition(edited.plan == changed && current.plan == changed && current.snapshot.events.count == 4)
        let localWork = current.snapshot.windows(plan.day)[MenuPeriod.rolling.rawValue].work
        precondition(localWork.requests == 2 && localWork.chats.first?.name == "Sample")
        let refreshed = try await b.sync(token: next.idToken, local: mini, plan: plan, zone: zone)
        precondition(refreshed.snapshot.events.filter(\.hermes).count == 1)
        _ = try await a.sync(token: first.idToken, local: laptop, plan: plan, zone: zone)
        let quiet = try await b.sync(token: next.idToken, local: mini, plan: plan, zone: zone)
        precondition(quiet.snapshot.events.count == 3 && !quiet.remotes.isEmpty)
        print("PASS • explicit edits, Hermes opt-in and removal, refreshed remote parts")

        let today = Calendar.billing.startOfDay(for: now)
        let report = OpenClawDay(date: today, tokens: 25074, cost: 0.0051)
        let revised = OpenClawDay(date: today, tokens: 27000, cost: 0.0062)
        let prior = OpenClawDay(date: today.addingTimeInterval(-172800), tokens: 40, cost: 0.00012)
        var source = laptop
        source.openClaw = [report, prior]
        let privateOnly = try await a.sync(token: first.idToken, local: source, plan: plan, zone: zone)
        precondition(privateOnly.snapshot.openClaw == [prior, report])
        let hidden = try await b.sync(token: next.idToken, local: mini, plan: plan, zone: zone)
        precondition(hidden.snapshot.openClaw.isEmpty)
        func share(_ data: Snapshot) async throws -> CloudStore.Result {
            try await a.sync(token: first.idToken, local: data, plan: plan, zone: zone, includeOpenClaw: true)
        }
        let shared = try await share(source)
        precondition(shared.snapshot.openClaw == privateOnly.snapshot.openClaw)
        let published = try await readIndex(first)
        source.openClaw.reverse()
        _ = try await share(source)
        let same = try await readIndex(first)
        precondition(same == published)
        let received = try await b.sync(token: next.idToken, local: mini, plan: plan, zone: zone)
        precondition(received.snapshot.openClaw == [prior, report] && received.snapshot.events.count == 3)
        precondition(received.snapshot.windows(plan.day)[4].total == quiet.snapshot.windows(plan.day)[4].total)
        // A partial scan with no local Codex events may never erase priced history.
        let standalone = Snapshot(date: now, openClaw: [revised])
        var partial = standalone
        partial.issues = 1
        try await denied(.unavailable) { _ = try await share(partial) }
        _ = try await share(standalone)
        let changedReport = try await b.sync(token: next.idToken, local: mini, plan: plan, zone: zone)
        precondition(changedReport.snapshot.openClaw == [revised] && changedReport.snapshot.events.count == 2)
        _ = try await a.sync(token: first.idToken, local: partial, plan: plan, zone: zone)
        let withdrawn = try await b.sync(token: next.idToken, local: mini, plan: plan, zone: zone)
        precondition(withdrawn.snapshot.openClaw.isEmpty && withdrawn.remotes.isEmpty)
        print("PASS • Google OpenClaw private view, opt-in, unchanged reports, replacement and withdrawal")
        try await b.delete(token: next.idToken)
        try await denied(.deleted) {
            _ = try await a.sync(token: first.idToken, local: laptop, plan: plan, zone: zone)
        }
        let replacement = try await b.sync(token: next.idToken, local: mini, plan: nil, zone: "UTC", restartAfterDelete: true)
        precondition(replacement.generation != initial.generation && replacement.devices == 1 && replacement.plan == nil)
        let old = client(deviceA, epoch: initial.generation)
        try await denied(.deleted) { try await old.delete(token: first.idToken) }
        try await denied(.deleted) {
            _ = try await old.sync(token: first.idToken, local: laptop, plan: plan, zone: zone)
        }
        print("PASS • deleted cloud history stays gone across relaunch, resumption and delayed writes")
        let fresh = client(deviceA)
        let big = Snapshot(events: (1...55_000).map(event), date: now)
        _ = try await fresh.sync(token: first.idToken, local: big, plan: plan, zone: zone)
        let large = try await b.sync(token: next.idToken, local: mini, plan: nil, zone: zone)
        precondition(large.remotes.count >= 14 && large.snapshot.events.count == 55_000)
        try await b.delete(token: next.idToken)
        print("PASS • multi-commit upload, 55K requests reassembled from immutable parts")

        let root = client(deviceA), peerStore = client(deviceB)
        _ = try await root.sync(token: first.idToken, local: laptop, plan: plan, zone: zone, restartAfterDelete: true)
        let days: [Event] = (0..<120).map { index in
            let item = event(index + 10)
            return Event(date: now.addingTimeInterval(-86400 * Double(index)), model: item.model,
                         counts: item.counts, cumulative: 0, identity: item.identity, owner: scope)
        }
        let history = Snapshot(events: days, date: now.addingTimeInterval(5))
        async let upload = root.sync(token: first.idToken, local: history, plan: plan, zone: zone)
        async let update = peerStore.sync(token: next.idToken, local: mini, plan: changed, zone: zone, editPlan: true)
        let (uploaded, editedPlan) = try await (upload, update)
        precondition(editedPlan.plan == changed && uploaded.generation == editedPlan.generation)
        let settled = try await readIndex(first)
        let latest = try await peerStore.sync(token: next.idToken, local: mini, plan: plan, zone: zone)
        precondition(latest.snapshot.events.count == 122 && latest.plan == changed && latest.remotes.count == 120)
        try await denied(.conflict) {
            _ = try await root.sync(token: first.idToken, local: laptop, plan: plan, zone: zone)
        }
        let onUploader = try await root.sync(token: first.idToken, local: history, plan: plan, zone: zone)
        precondition(onUploader.plan == changed && onUploader.snapshot.events.count == 122)
        precondition(onUploader.devices == 2 && onUploader.generation == latest.generation)
        let afterRefresh = try await readIndex(first)
        precondition(afterRefresh == settled, "Both writes must finish without needing a repair on refresh")
        try await peerStore.delete(token: next.idToken)
        print("PASS • 120-day history, simultaneous plan and usage changes, stale write rejection")
    }
}
