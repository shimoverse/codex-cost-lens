import Foundation
import CryptoKit

enum SyncFailure: Error {
    case invalid, expired, differentAccount, offline, oversized, storage, wrongCode
}

// Fixed wire format. Never copy arbitrary strings from logs into a sync message.
// 32 hex digits, milliseconds, 4 counters, model number, source flag.
struct SyncBatch: Codable {
    static let width = 58
    static let limit = 12 * 1024 * 1024
    static let models = ["gpt-5.6-luna","gpt-5.6-terra","gpt-5.6-sol","gpt-6-luna",
                         "gpt-6-sol","gpt-6-astra","gpt-6.1-sol","gpt-6.1-terra",
                         "gpt-6.2-sol","gpt-6.2-astra","gpt-6.3-astra"]
    let device: UUID
    var captured: Date
    let partial: Bool
    let version: Data
    var bytes: Data?
    // Older Macs ignore this optional field. Preserve the original records and
    // their digest. Each extra record is an effort code and one big-endian count.
    private static let detailWidth = 5
    var details: Data?
    // Optional extensions. One delivered speed byte per priced request. Each
    // tool receipt is a 32-hex digest prefix, a millisecond timestamp and kind.
    private static let toolWidth = 41
    var speeds: Data?
    var actions: Data?
    // Always send the small daily summary, independently of cached event
    // bytes. An absent field (including from a legacy Mac) withdraws it.
    var openClaw: [OpenClawDay]?
    var openClawBytes: Int { (openClaw?.count ?? 0) * 128 }

    private func validateOpenClaw() throws {
        guard let days = openClaw else { return }
        guard (1...136).contains(days.count),
              Set(days.map(\.date)).count == days.count,
              days.allSatisfy({ day in
                  day.date <= captured && day.date >= captured.addingTimeInterval(-135 * 86400) &&
                  day.date.timeIntervalSince1970.truncatingRemainder(dividingBy: 60) == 0 && day.valid
              }) else { throw SyncFailure.invalid }
    }

    var cacheVersion: Data {
        let base = details.map { Data(SHA256.hash(data: version + $0)) } ?? version
        guard speeds != nil || actions != nil else { return base }
        var hasher = SHA256()
        hasher.update(data: base)
        hasher.update(data: Data([speeds == nil ? 0 : 1, actions == nil ? 0 : 1]))
        if let speeds { hasher.update(data: speeds) }
        if let actions { hasher.update(data: actions) }
        return Data(hasher.finalize())
    }

    init(_ snapshot: Snapshot, device: UUID, scope: String, includeHermes: Bool,
         includeOpenClaw: Bool = false) throws {
        var buffer = Data()
        var extra = Data(), hasDetails = false
        var tiers = Data(), receipts = Data()
        var partial = snapshot.issues > 0
        func append<T: FixedWidthInteger>(_ number: T) {
            withUnsafeBytes(of: number.bigEndian) { buffer.append(contentsOf: $0) }
        }
        for event in snapshot.events {
            if event.hermes && !includeHermes { continue }
            let c = event.counts
            guard event.hermes || event.owner == scope, event.identity.utf8.count == 64,
                  event.identity.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  let model = Self.models.firstIndex(of: event.model),
                  c.estimate(event.model) != nil,
                  let input = UInt32(exactly: c.input_tokens),
                  let cache = UInt32(exactly: c.cached_input_tokens ?? 0),
                  let write = UInt32(exactly: c.cache_write_input_tokens ?? 0),
                  let output = UInt32(exactly: c.output_tokens),
                  event.date <= snapshot.date else { partial = true; continue }
            guard buffer.count + Self.width <= Self.limit else { throw SyncFailure.oversized }
            buffer.append(contentsOf: event.identity.utf8.prefix(32))
            append(Int64((event.date.timeIntervalSince1970 * 1000).rounded()))
            append(input); append(cache); append(write); append(output)
            buffer.append(UInt8(model)); buffer.append(event.hermes ? 1 : 0)
            tiers.append(event.speed.rawValue)
            extra.append(event.effort.rawValue)
            let reasoning = event.validReasoning.flatMap(UInt32.init(exactly:)) ?? UInt32.max
            withUnsafeBytes(of: reasoning.bigEndian) { extra.append(contentsOf: $0) }
            hasDetails = hasDetails || event.effort != .unreported || reasoning != UInt32.max
        }
        self.device = device
        captured = snapshot.date
        version = Data(SHA256.hash(data: buffer))
        bytes = buffer
        if includeOpenClaw {
            let floor = snapshot.date.addingTimeInterval(-135 * 86400)
            let days = snapshot.openClaw.filter { $0.date >= floor }.sorted { $0.date < $1.date }
            if !days.isEmpty { openClaw = days }
        }
        // Preserve the full priced history even at the existing transfer limit.
        var space = Self.limit - buffer.count
        if tiers.contains(where: { $0 != 0 }) {
            if tiers.count <= space {
                speeds = tiers
                space -= tiers.count
            } else { partial = true }
        }
        if hasDetails && extra.count <= space {
            details = extra
            space -= extra.count
        }
        for tool in snapshot.tools where tool.owner == scope && tool.date <= snapshot.date {
            guard receipts.count + Self.toolWidth <= space else { partial = true; break }
            guard tool.identity.utf8.count == 64, tool.identity.utf8.allSatisfy(Self.hex),
                  let ms = Int64(exactly: (tool.date.timeIntervalSince1970 * 1000).rounded()) else {
                partial = true
                continue
            }
            receipts.append(contentsOf: tool.identity.utf8.prefix(32))
            withUnsafeBytes(of: ms.bigEndian) { receipts.append(contentsOf: $0) }
            receipts.append(tool.kind.rawValue)
        }
        actions = receipts.isEmpty ? nil : receipts
        self.partial = partial
        try validateOpenClaw()
        guard openClawBytes <= space - receipts.count else { throw SyncFailure.oversized }
    }

    private static func hex(_ c: UInt8) -> Bool { (48...57).contains(c) || (97...102).contains(c) }

    func sameContent(as other: Self) -> Bool {
        device == other.device && partial == other.partial &&
            cacheVersion == other.cacheVersion && openClaw == other.openClaw
    }

    func withCaptured(_ date: Date) -> Self? {
        guard date >= captured else { return nil }
        var copy = self
        copy.captured = date
        guard (try? copy.validateOpenClaw()) != nil else { return nil }
        return copy
    }

    func sending(ifNewTo known: Data?) -> Self {
        var copy = self
        if known == cacheVersion {
            copy.bytes = nil
            copy.details = nil
            copy.speeds = nil
            copy.actions = nil
        } else if known == version {
            copy.bytes = nil
        }
        return copy
    }

    func restored(from old: Self?, now: Date = Date()) throws -> Self {
        var copy = self
        if bytes == nil, old?.device == device, old?.version == version {
            copy.bytes = old?.bytes
            copy.details = details ?? old?.details
            if details == nil && speeds == nil && actions == nil {
                copy.speeds = old?.speeds
                copy.actions = old?.actions
            }
        }
        guard let data = copy.bytes, data.count <= Self.limit, data.count % Self.width == 0,
              captured <= now.addingTimeInterval(300), Data(SHA256.hash(data: data)) == version
        else { throw SyncFailure.invalid }
        if let extra = copy.details, data.count + extra.count > Self.limit ||
            extra.count != data.count / Self.width * Self.detailWidth { copy.details = nil }
        var payloadBytes = data.count
        payloadBytes += copy.details?.count ?? 0
        payloadBytes += copy.speeds?.count ?? 0
        payloadBytes += copy.actions?.count ?? 0
        try copy.validateOpenClaw()
        payloadBytes += copy.openClawBytes
        guard payloadBytes <= Self.limit else { throw SyncFailure.oversized }
        if let tiers = copy.speeds {
            guard tiers.count == data.count / Self.width,
                  tiers.allSatisfy({ ServedSpeed(rawValue: $0) != nil }) else { throw SyncFailure.invalid }
        }
        _ = try copy.tools()
        return copy
    }

    private func tools() throws -> [ToolEvent] {
        guard let actions else { return [] }
        guard actions.count <= Self.limit, actions.count % Self.toolWidth == 0 else { throw SyncFailure.invalid }
        return try actions.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [ToolEvent] in
            var result = [ToolEvent]()
            for start in stride(from: 0, to: raw.count, by: Self.toolWidth) {
                let id = raw[start..<start+32]
                let ms = Int64(bigEndian: raw.loadUnaligned(fromByteOffset: start + 32, as: Int64.self))
                let date = Date(timeIntervalSince1970: Double(ms)/1000)
                guard id.allSatisfy(Self.hex), date <= captured.addingTimeInterval(1),
                      let kind = ToolKind(rawValue: raw[start+40]) else { throw SyncFailure.invalid }
                result.append(ToolEvent(date: date, kind: kind, identity: String(decoding: id, as: UTF8.self), owner: nil))
            }
            return result
        }
    }

    func events() throws -> [Event] {
        guard let bytes, bytes.count % Self.width == 0 else { throw SyncFailure.invalid }
        let hasDetails = details?.count == bytes.count / Self.width * Self.detailWidth
        return try bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Event] in
            var list = [Event]()
            list.reserveCapacity(raw.count / Self.width)
            for start in stride(from: 0, to: raw.count, by: Self.width) {
                func count(_ offset: Int) -> Int {
                    Int(UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: start + offset, as: UInt32.self)))
                }
                let id = raw[start..<start+32]
                let ms = Int64(bigEndian: raw.loadUnaligned(fromByteOffset: start + 32, as: Int64.self))
                let m = Int(raw[start+56]), kind = raw[start+57]
                guard Self.models.indices.contains(m), kind <= 1,
                      id.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                    throw SyncFailure.invalid
                }
                let date = Date(timeIntervalSince1970: Double(ms)/1000)
                let counts = Counts(input_tokens:count(40), cached_input_tokens:count(44),
                                    cache_write_input_tokens:count(48), output_tokens:count(52), total_tokens:nil)
                guard date <= captured.addingTimeInterval(1), counts.estimate(Self.models[m]) != nil else {
                    throw SyncFailure.invalid
                }
                var event = Event(date: date, model: Self.models[m], counts: counts, cumulative: 0,
                                  identity: String(decoding: id, as: UTF8.self), hermes: kind == 1)
                if let speeds, speeds.count == raw.count / Self.width {
                    event.speed = ServedSpeed(rawValue: speeds[speeds.startIndex + list.count]) ?? .unknown
                }
                if hasDetails, let details {
                    let offset = details.startIndex + list.count * Self.detailWidth
                    event.effort = ReasoningEffort(rawValue: details[offset]) ?? .unreported
                    let n = details[(offset+1)..<(offset+Self.detailWidth)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                    if n != UInt32.max && Int(n) <= counts.output_tokens { event.reasoningTokens = Int(n) }
                }
                list.append(event)
            }
            return list
        }
    }

    // Rebuild from the latest snapshot of each origin. An offline source stays visible.
    static func combined(_ batches: [Self], now: Date, weekly: WeeklyUsage?,
                         localOpenClaw: (device: UUID, days: [OpenClawDay])? = nil) throws -> Snapshot {
        var seen = [String:Int]()
        var tools = [String:ToolEvent]()
        var conflicts = Set<String>()
        var snapshot = Snapshot(date: now, weekly: weekly)
        let floor = now.addingTimeInterval(-135 * 86400)
        var reports = [UUID: [OpenClawDay]]()
        for batch in batches.sorted(by: { $0.device.uuidString < $1.device.uuidString }) {
            if let days = batch.openClaw {
                try batch.validateOpenClaw()
                // One complete report per Mac, even when Google splits that
                // Mac's requests into several parts.
                guard reports[batch.device] == nil || reports[batch.device] == days else { throw SyncFailure.invalid }
                reports[batch.device] = days
            }
            if batch.partial { snapshot.issues += 1 }
            for action in try batch.tools() where action.date >= floor && action.date <= now {
                if let prior = tools[action.identity], prior.kind != action.kind {
                    conflicts.insert(action.identity)
                }
                if action.date < (tools[action.identity]?.date ?? .distantFuture) {
                    tools[action.identity] = action
                }
            }
            for event in try batch.events() where event.date >= floor && event.date <= now {
                if let i = seen[event.identity] {
                    snapshot.events[i].fillDetails(from:event)
                } else {
                    seen[event.identity] = snapshot.events.count
                    snapshot.events.append(event)
                }
            }
        }
        if let localOpenClaw { reports[localOpenClaw.device] = localOpenClaw.days }
        guard reports.count <= 6 else { throw SyncFailure.invalid }
        // Leave same-day rows from different Macs separate until the dashboard
        // groups them in the billing calendar. The token limit is per source.
        snapshot.openClaw = reports.values.joined().filter { $0.valid && $0.date >= floor && $0.date <= now }
            .sorted { ($0.date, $0.tokens, $0.cost) < ($1.date, $1.tokens, $1.cost) }
        snapshot.tools = tools.values.filter { !conflicts.contains($0.identity) }.sorted { $0.identity < $1.identity }
        return snapshot
    }
}

// A primary Mac keeps one independent secret per secondary Mac.
// Only the primary can add devices. No secret is shared between secondary Macs.
struct SyncState: Codable {
    let id: UUID
    let primary: UUID
    let owner: String
    var secrets: [UUID: Data]
    var sources: [SyncBatch]
    var plan: Plan?
    var zone: String
    var includeHermes: Bool
    var includeOpenClaw: Bool?
    var hosting: Bool { id == primary }
    var calendar: Calendar {
        var calendar = Calendar.billing
        calendar.timeZone = TimeZone(identifier: zone) ?? .current
        return calendar
    }
    func sameContent(as other: Self) -> Bool {
        id == other.id && primary == other.primary && owner == other.owner &&
            secrets == other.secrets && plan == other.plan && zone == other.zone &&
            includeHermes == other.includeHermes && includeOpenClaw == other.includeOpenClaw &&
            sources.count == other.sources.count &&
            zip(sources, other.sources).allSatisfy { $0.sameContent(as: $1) }
    }

    func validate() throws {
        guard let _ = TimeZone(identifier: zone), !secrets.isEmpty, secrets.count <= 5,
              secrets.values.allSatisfy({ $0.count == 16 }), secrets[id] == nil,
              hosting || (secrets.count == 1 && secrets[primary] != nil),
              sources.count <= 5, Set(sources.map(\.device)).count == sources.count,
              sources.allSatisfy({ $0.device != id && (!hosting || secrets[$0.device] != nil) }),
              plan == nil || plan.flatMap({ Plan(day: $0.day, price: $0.price) }) == plan
        else { throw SyncFailure.invalid }
    }
}

struct SyncStore {
    private static let ioLock = NSLock()
    let folder: URL
    static var standard: Self {
        let location = Bundle.main.bundleIdentifier == "local.costlens.CodexMeter.community"
            ? "Cost Lens Community/Local Sync" : "Cost Lens/Local Sync"
        return Self(folder: FileManager.default.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0]
             .appendingPathComponent(location, isDirectory:true))
    }
    private var file: URL { folder.appendingPathComponent("devices-v1.plist") }
    private func checkFolder() throws {
        let attributes = try? FileManager.default.attributesOfItem(atPath:folder.path)
        if let attributes, attributes[.type] as? FileAttributeType != .typeDirectory { throw SyncFailure.storage }
    }
    func load() throws -> SyncState? {
        Self.ioLock.lock(); defer { Self.ioLock.unlock() }
        try checkFolder()
        guard FileManager.default.fileExists(atPath:file.path) else { return nil }
        let state = try PropertyListDecoder().decode(SyncState.self, from:Data(contentsOf:file))
        try state.validate()
        return state
    }
    func save(_ state: SyncState?) throws {
        Self.ioLock.lock(); defer { Self.ioLock.unlock() }
        try checkFolder()
        let fm = FileManager.default
        guard let state else {
            if fm.fileExists(atPath:file.path) { try fm.removeItem(at:file) }
            return
        }
        try state.validate()
        try fm.createDirectory(at:folder, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        let flags = try folder.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey])
        guard flags.isSymbolicLink != true, flags.isDirectory == true else { throw SyncFailure.storage }
        try fm.setAttributes([.posixPermissions:0o700], ofItemAtPath:folder.path)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(state).write(to:file, options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600], ofItemAtPath:file.path)
    }
}
