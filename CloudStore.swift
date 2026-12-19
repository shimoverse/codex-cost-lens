import Foundation
import CryptoKit

/// One instance per signed-in Firebase user, Codex workspace and Mac. No credentials
/// or server data are persisted here. Callers must discard this actor on sign-out.
actor CloudStore {
    enum Failure: Error {
        case authorization, conflict, invalid, tooLarge, unavailable, deleted
    }

    struct Result {
        let snapshot: Snapshot
        let remotes: [SyncBatch]
        let plan: Plan?
        let zone: String
        let devices: Int
        let checked: Date
        let generation: UUID
    }

    private struct Source: Codable, Equatable {
        let device: UUID
        let captured: Date
        let parts: [String]
    }

    /// One small manifest read per refresh. A content hash covers every byte of
    /// each part including its device, optional effort, speed and tool receipts.
    private struct Manifest: Codable, Equatable {
        let format: Int
        var plan: Plan?
        var zone: String
        var sources: [Source] = []
        // Unpublished parts of a large upload or old parts awaiting cleanup.
        var pending: [String] = []

        var ids: Set<String> { Set(sources.flatMap(\.parts)) }

        func validate() throws {
            let all = sources.flatMap(\.parts) + pending
            guard format == 1, TimeZone(identifier: zone) != nil,
                  plan.map({ Plan(day: $0.day, price: $0.price) == $0 }) ?? true,
                  sources.count <= 6, Set(sources.map(\.device)).count == sources.count,
                  sources.allSatisfy({ $0.parts.count <= 226 && $0.captured <= Date().addingTimeInterval(300) }),
                  all.count <= 1582, all.count == Set(all).count,
                  all.allSatisfy(CloudStore.validID) else { throw Failure.invalid }
        }
    }

    private struct Local {
        let source: Source
        let payloads: [String: Data]
        let batches: [SyncBatch]
    }

    private let projectID, uid, scope: String
    private let device: UUID
    private let emulator: URL?
    private var generation: UUID?
    private var cache: [String: SyncBatch] = [:]
    private var busy = false

    init(projectID: String, uid: String, scope: String, device: UUID,
         emulator: URL? = nil, generation: UUID? = nil) {
        self.projectID = projectID
        self.uid = uid
        self.scope = scope
        self.device = device
        self.emulator = emulator
        self.generation = generation
    }

    private static func validID(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func makeLocal(_ snapshot: Snapshot, includeHermes: Bool, includeOpenClaw: Bool) throws -> Local {
        let now = Date()
        let floor = now.addingTimeInterval(-135 * 86400)
        guard snapshot.date <= now.addingTimeInterval(300) else { throw Failure.invalid }
        var days = [Int: Snapshot]()
        for e in snapshot.events where e.date >= floor && e.date <= snapshot.date {
            guard e.hermes ? includeHermes : e.owner == scope else { continue }
            days[Int(e.date.timeIntervalSince1970 / 86400), default: Snapshot()].events.append(e)
        }
        for t in snapshot.tools where t.owner == scope && t.date >= floor && t.date <= snapshot.date {
            days[Int(t.date.timeIntervalSince1970 / 86400), default: Snapshot()].tools.append(t)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var ids = [String](), payloads = [String: Data](), batches = [SyncBatch]()
        var total = 0
        func append(_ batch: SyncBatch) throws {
            let data = try encoder.encode(batch)
            total += data.count
            guard ids.count < 226, data.count <= 393216, total <= 17 * 1024 * 1024 else { throw Failure.tooLarge }
            let id = Self.hash(data)
            ids.append(id)
            payloads[id] = data
            batches.append(batch)
        }
        // A single, independently replaceable part works even on days with no
        // local Codex events. Keep its timestamp stable across identical scans.
        if includeOpenClaw {
            let reports = snapshot.openClaw.filter { $0.date >= floor && $0.date <= snapshot.date }
            if let latest = reports.map(\.date).max() {
                let input = Snapshot(date: latest, openClaw: reports)
                try append(SyncBatch(input, device: device, scope: scope, includeHermes: false, includeOpenClaw: true))
            }
        }
        // Stable UTC buckets keep older days byte-identical as new work arrives.
        // Split busy days by record count, well below Firestore's 1 MiB cap.
        for day in days.keys.sorted() {
            try Task.checkCancellation()
            guard var records = days[day] else { continue }
            records.events.sort { ($0.date, $0.identity) < ($1.date, $1.identity) }
            records.tools.sort { ($0.date, $0.identity) < ($1.date, $1.identity) }
            var i = 0, j = 0
            while i < records.events.count || j < records.tools.count {
                let end = min(i + 4096, records.events.count)
                let more = min(j + 4096 - (end - i), records.tools.count)
                let events = Array(records.events[i..<end]), tools = Array(records.tools[j..<more])
                i = end
                j = more
                let date = max(events.last?.date ?? .distantPast, tools.last?.date ?? .distantPast)
                let input = Snapshot(events: events, date: date, tools: tools)
                let batch = try SyncBatch(input, device: device, scope: scope, includeHermes: includeHermes)
                if batch.bytes?.isEmpty == true && batch.actions == nil { continue }
                try append(batch)
            }
        }
        return Local(source: Source(device: device, captured: snapshot.date, parts: ids),
                     payloads: payloads, batches: batches)
    }

    private func connection(_ token: String) throws -> Firestore {
        guard !scope.isEmpty, !token.isEmpty, !token.contains("\r"), !token.contains("\n"),
              projectID.range(of: #"^[a-z][a-z0-9-]{4,28}[a-z0-9]$"#, options: .regularExpression) != nil,
              uid.range(of: #"^[0-9A-Za-z_-]{1,128}$"#, options: .regularExpression) != nil
        else { throw Failure.invalid }
        if let emulator {
            guard projectID.hasPrefix("demo-"), emulator.scheme == "http",
                  ["127.0.0.1", "localhost"].contains(emulator.host), emulator.user == nil,
                  emulator.password == nil, emulator.query == nil, emulator.fragment == nil,
                  emulator.path.isEmpty || emulator.path == "/" else { throw Failure.invalid }
        }
        let path = "users/" + uid + "/spaces/" + digest(uid + ":" + scope)
        return Firestore(project: projectID, path: path, token: token, emulator: emulator)
    }

    func sync(token: String, local: Snapshot, plan: Plan?, zone: String, editPlan: Bool = false,
              includeHermes: Bool = false, includeOpenClaw: Bool = false,
              restartAfterDelete: Bool = false) async throws -> Result {
        guard !busy else { throw Failure.conflict }
        busy = true
        defer { busy = false }
        let db = try connection(token)
        let own = try makeLocal(local, includeHermes: includeHermes, includeOpenClaw: includeOpenClaw)
        var expectedGeneration = generation
        var pendingRevision: String?
        var waits = 0
        var attempt = 0
        let retries = 4
        while true {
            do {
                let doc = try await db.get()
                if let expectedGeneration, expectedGeneration != doc?.generation && !restartAfterDelete {
                    throw Failure.deleted
                }
                // A device that disconnects mid-delete may never come back.
                // Finish the purge under the same generation before any restart.
                if let doc, doc.status == "deleting" {
                    cache = [:]
                    try await finishDeletion(doc.generation, revision: doc.revision, db: db)
                    throw Failure.deleted
                }
                if doc?.status == "deleted" && !restartAfterDelete { throw Failure.deleted }
                let current: UUID
                let original: Manifest
                if let doc, doc.status == "active" {
                    current = doc.generation
                    expectedGeneration = current
                    original = try doc.manifest()
                    // Pending parts may still be uploading on another Mac.
                    // Wait while the revision advances instead of deleting its
                    // work. A stalled upload still goes through normal cleanup.
                    if !original.pending.isEmpty, pendingRevision != doc.revision, waits < 16 {
                        pendingRevision = doc.revision
                        waits += 1
                        try await Task.sleep(for: .milliseconds(350))
                        continue
                    }
                } else {
                    current = UUID()
                    original = Manifest(format: 1, plan: nil, zone: zone)
                }
                var state = original
                let boundary = Date().addingTimeInterval(-135 * 86400)
                // An unchanged part set needs no heartbeat. Age out inactive
                // sources and their contents as active Macs continue syncing.
                state.sources.removeAll { $0.device != device && $0.captured < boundary }
                if let index = state.sources.firstIndex(where: { $0.device == device }) {
                    let prior = state.sources[index]
                    if own.source.parts != prior.parts {
                        // Retrying cannot make this scan newer.
                        guard local.date >= prior.captured else { break }
                        // An incomplete Codex scan must not erase priced records
                        // because a separate OpenClaw report happened to arrive.
                        if local.issues > 0 && own.batches.allSatisfy({ $0.openClaw != nil }) && !prior.parts.isEmpty {
                            guard prior.parts.count == 1,
                                  let old = try await fetch([prior], generation: current, db: db).values.first,
                                  old.openClaw != nil, old.bytes?.isEmpty == true, old.actions == nil
                            else { throw Failure.unavailable }
                        }
                        state.sources[index] = own.source
                    }
                } else {
                    guard state.sources.count < 6 else { throw Failure.tooLarge }
                    state.sources.append(own.source)
                }
                if editPlan || (state.plan == nil && plan != nil) {
                    state.plan = plan
                    state.zone = zone
                }
                state.pending = []
                try state.validate()
                let peers = state.sources.filter { $0.device != device }
                let received = try await fetch(peers, generation: current, db: db)
                let remotes = peers.flatMap(\.parts).compactMap { received[$0] }
                let merged = try SyncBatch.combined(own.batches + remotes, local: local, scope: scope, device: device)
                // Validate all existing contents before publishing this Mac's data.
                if state != original || doc?.status != "active" {
                    try await publish(state, original: original, own: own, revision: doc?.revision,
                                      generation: current, db: db)
                }
                try Task.checkCancellation()
                generation = current
                cache = received
                return Result(snapshot: merged, remotes: remotes, plan: state.plan, zone: state.zone,
                              devices: state.sources.count, checked: Date(), generation: current)
            } catch Failure.conflict where attempt < retries {
                let delay = UInt64.random(in: 80_000_000...240_000_000) << attempt
                attempt += 1
                try await Task.sleep(nanoseconds: delay)
            }
        }
        throw Failure.conflict
    }

    private func fetch(_ sources: [Source], generation: UUID, db: Firestore) async throws -> [String: SyncBatch] {
        var needed = sources.flatMap(\.parts).filter { cache[$0] == nil }[...]
        var loaded = [String: SyncBatch]()
        while !needed.isEmpty {
            let group = Array(needed.prefix(16))
            let parts = try await db.parts(group, generation: generation)
            for id in group {
                guard let data = parts[id], Self.hash(data) == id else { throw Failure.invalid }
                let batch = try JSONDecoder().decode(SyncBatch.self, from: data)
                let valid = try batch.restored(from: nil)
                guard valid.details == batch.details else { throw Failure.invalid }
                loaded[id] = valid
            }
            needed = needed.dropFirst(group.count)
        }
        for source in sources {
            var size = 0
            for id in source.parts {
                guard let batch = loaded[id] ?? cache[id], batch.device == source.device else { throw Failure.invalid }
                size += batch.bytes?.count ?? 0
                size += batch.details?.count ?? 0
                size += batch.speeds?.count ?? 0
                size += batch.actions?.count ?? 0
                size += batch.openClawBytes
                guard size <= 13 * 1024 * 1024 else { throw Failure.tooLarge }
                loaded[id] = batch
            }
        }
        return loaded
    }

    /// Most changes are a single atomic write. If a first upload spans multiple
    /// commits, readers still see the previous complete version until the last
    /// commit. Pending hashes make interrupted uploads discoverable for cleanup.
    private func publish(_ state: Manifest, original: Manifest, own: Local, revision: String?,
                         generation: UUID, db: Firestore) async throws {
        var prior = original
        var rev = revision
        func save(_ manifest: Manifest, add: [String: Data], remove: [String]) async throws -> String {
            try manifest.validate()
            return try await db.commit(status: "active", generation: generation, revision: rev,
                                      data: JSONEncoder().encode(manifest), add: add, remove: remove)
        }
        while !prior.pending.isEmpty {
            let removed = Array(prior.pending.prefix(200))
            prior.pending.removeFirst(removed.count)
            rev = try await save(prior, add: [:], remove: removed)
        }
        let persisted = prior.ids
        var added = [String: Data](), size = 0
        for id in own.source.parts where !persisted.contains(id) {
            guard let data = own.payloads[id] else { throw Failure.invalid }
            // The rules check getAfter(root) on each create. Stay within the
            // 20-call limit even if a backend does not cache repeated lookups.
            if size + data.count > 4 * 1024 * 1024 || added.count >= 18 {
                prior.pending.append(contentsOf: added.keys)
                rev = try await save(prior, add: added, remove: [])
                added = [:]
                size = 0
            }
            added[id] = data
            size += data.count
        }
        var final = state
        let obsolete = Array(persisted.subtracting(state.ids))
        final.pending = Array(obsolete.dropFirst(200))
        rev = try await save(final, add: added, remove: Array(obsolete.prefix(200)))
        while !final.pending.isEmpty {
            let removed = Array(final.pending.prefix(200))
            final.pending.removeFirst(removed.count)
            rev = try await save(final, add: [:], remove: removed)
        }
    }

    /// Close the generation first. No more parts can be created while deletion
    /// runs. A failed purge remains resumable by another explicitly requested delete.
    func delete(token: String) async throws {
        guard !busy else { throw Failure.conflict }
        busy = true
        defer { busy = false }
        let db = try connection(token)
        let doc = try await db.get()
        if doc?.status == "deleted" { cache = [:]; return }
        if let generation, doc?.generation != generation { throw Failure.deleted }
        let epoch = doc?.generation ?? UUID()
        var rev = doc?.revision
        if doc?.status != "deleting" {
            rev = try await db.commit(status: "deleting", generation: epoch, revision: rev)
        }
        cache = [:]
        guard let rev else { throw Failure.invalid }
        try await finishDeletion(epoch, revision: rev, db: db)
    }

    private func finishDeletion(_ epoch: UUID, revision: String, db: Firestore) async throws {
        for _ in 0..<16 {
            let versions = try await db.list(generation: epoch)
            if versions.isEmpty {
                _ = try await db.commit(status: "deleted", generation: epoch, revision: revision)
                return
            }
            try await db.purge(versions)
        }
        throw Failure.tooLarge
    }

    private struct Root {
        let generation: UUID
        let status: String
        let revision: String
        let payload: Data?

        func manifest() throws -> Manifest {
            guard let payload, payload.count <= 196608 else { throw Failure.invalid }
            let manifest = try JSONDecoder().decode(Manifest.self, from: payload)
            try manifest.validate()
            return manifest
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private struct Firestore {
        private static let session: URLSession = {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = 25
            config.timeoutIntervalForResource = 50
            return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        }()
        private let server, db, root, token: String
        private let started = Date()
        private typealias Object = [String: Any]

        init(project: String, path: String, token: String, emulator: URL?) {
            server = (emulator?.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                      ?? "https://firestore.googleapis.com") + "/v1/"
            db = "projects/\(project)/databases/(default)/documents"
            root = db + "/" + path
            self.token = token
        }

        private func request(_ path: String, body: Object? = nil, allowMissing: Bool = false) async throws -> Any? {
            try Task.checkCancellation()
            guard Date().timeIntervalSince(started) < 240, let url = URL(string: server + path) else {
                throw Failure.unavailable
            }
            var request = URLRequest(url: url)
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            if let body {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let (data, response) = try await Self.session.data(for: request)
            try Task.checkCancellation()
            guard data.count <= 10 * 1024 * 1024, let http = response as? HTTPURLResponse else {
                throw Failure.invalid
            }
            if http.statusCode == 404 && allowMissing { return nil }
            let content = try? JSONSerialization.jsonObject(with: data)
            switch http.statusCode {
            case 200:
                guard let content else { throw Failure.invalid }
                return content
            case 401, 403: throw Failure.authorization
            case 409: throw Failure.conflict
            case 400:
                let error = (content as? Object)?["error"] as? Object
                if error?["status"] as? String == "FAILED_PRECONDITION" { throw Failure.conflict }
                throw Failure.invalid
            default: throw Failure.unavailable
            }
        }

        private func string(_ fields: Object, _ key: String) -> String? {
            (fields[key] as? [String: String])?["stringValue"]
        }

        private func bytes(_ fields: Object) -> Data? {
            guard let value = (fields["payload"] as? [String: String])?["bytesValue"] else { return nil }
            return Data(base64Encoded: value)
        }

        func get() async throws -> Root? {
            guard let data = try await request(root, allowMissing: true) else { return nil }
            guard let record = data as? Object, record["name"] as? String == root,
                  let revision = record["updateTime"] as? String,
                  let fields = record["fields"] as? Object,
                  let id = string(fields, "generation"), let generation = UUID(uuidString: id),
                  let status = string(fields, "status"), ["active", "deleting", "deleted"].contains(status)
            else { throw Failure.invalid }
            return Root(generation: generation, status: status, revision: revision, payload: bytes(fields))
        }

        private func path(_ id: String) -> String { root + "/parts/" + id }

        private func identifier(_ doc: Object) throws -> String {
            guard let name = doc["name"] as? String, let last = name.split(separator: "/").last,
                  CloudStore.validID(String(last)), path(String(last)) == name else { throw Failure.invalid }
            return String(last)
        }

        func parts(_ ids: [String], generation: UUID) async throws -> [String: Data] {
            guard let rows = try await request(db + ":batchGet", body: ["documents": ids.map(path)]) as? [Object]
            else { throw Failure.invalid }
            var result = [String: Data]()
            for row in rows {
                if row["missing"] != nil { throw Failure.conflict }
                guard let doc = row["found"] as? Object,
                      let fields = doc["fields"] as? Object, string(fields, "generation") == generation.uuidString,
                      let data = bytes(fields), data.count <= 393216 else { throw Failure.invalid }
                result[try identifier(doc)] = data
            }
            return result
        }

        func commit(status: String, generation: UUID, revision: String?, data: Data? = nil,
                    add: [String: Data] = [:], remove: [String] = []) async throws -> String {
            let generationValue = ["stringValue": generation.uuidString]
            var fields = ["generation": generationValue, "status": ["stringValue": status]]
            if let data {
                guard data.count <= 196608 else { throw Failure.tooLarge }
                fields["payload"] = ["bytesValue": data.base64EncodedString()]
            }
            let precondition: Object = revision.map { ["updateTime": $0] } ?? ["exists": false]
            var writes: [Object] = [["update": ["name": root, "fields": fields], "currentDocument": precondition]]
            for (id, bytes) in add {
                let values = ["generation": generationValue, "payload": ["bytesValue": bytes.base64EncodedString()]]
                writes.append(["update": ["name": path(id), "fields": values], "currentDocument": ["exists": false]])
            }
            writes += remove.map { ["delete": path($0)] }
            guard let response = try await request(db + ":commit", body: ["writes": writes]) as? Object,
                  let results = response["writeResults"] as? [Object],
                  let next = results.first?["updateTime"] as? String else { throw Failure.invalid }
            return next
        }

        func list(generation: UUID) async throws -> [String: String] {
            let path = root + "/parts?mask.fieldPaths=generation&pageSize=200"
            guard let result = try await request(path) as? Object else { throw Failure.invalid }
            if result["documents"] == nil && result["nextPageToken"] == nil { return [:] }
            guard let docs = result["documents"] as? [Object], !docs.isEmpty else { throw Failure.invalid }
            var versions = [String: String]()
            for doc in docs {
                guard let fields = doc["fields"] as? Object, string(fields, "generation") == generation.uuidString,
                      let version = doc["updateTime"] as? String else { throw Failure.conflict }
                versions[try identifier(doc)] = version
            }
            return versions
        }

        func purge(_ versions: [String: String]) async throws {
            // A resumed deletion must not remove identically hashed records
            // uploaded later by another Mac after an explicit restart.
            let writes: [Object] = versions.map {
                ["delete": path($0.key), "currentDocument": ["updateTime": $0.value]]
            }
            _ = try await request(db + ":commit", body: ["writes": writes])
        }
    }
}
