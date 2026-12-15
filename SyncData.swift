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
    let captured: Date
    let partial: Bool
    let version: Data
    var bytes: Data?
    // Older Macs ignore this optional field. Preserve the original records and
    // their digest. Each extra record is an effort code and one big-endian count.
    private static let detailWidth = 5
    var details: Data?
    var cacheVersion: Data {
        guard let details else { return version }
        return Data(SHA256.hash(data: version + details))
    }

    init(_ snapshot: Snapshot, device: UUID, scope: String, includeHermes: Bool) throws {
        var buffer = Data()
        var extra = Data(), hasDetails = false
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
            extra.append(event.effort.rawValue)
            let reasoning = event.validReasoning.flatMap(UInt32.init(exactly:)) ?? UInt32.max
            withUnsafeBytes(of: reasoning.bigEndian) { extra.append(contentsOf: $0) }
            hasDetails = hasDetails || event.effort != .unreported || reasoning != UInt32.max
        }
        self.device = device
        self.partial = partial
        captured = snapshot.date
        version = Data(SHA256.hash(data: buffer))
        bytes = buffer
        // Preserve the full priced history even at the existing transfer limit.
        details = hasDetails && buffer.count + extra.count <= Self.limit ? extra : nil
    }

    func sending(ifNewTo known: Data?) -> Self {
        var copy = self
        if known == cacheVersion {
            copy.bytes = nil
            copy.details = nil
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
        }
        guard let data = copy.bytes, data.count <= Self.limit, data.count % Self.width == 0,
              captured <= now.addingTimeInterval(300), Data(SHA256.hash(data: data)) == version
        else { throw SyncFailure.invalid }
        if let extra = copy.details, data.count + extra.count > Self.limit ||
            extra.count != data.count / Self.width * Self.detailWidth { copy.details = nil }
        return copy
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
    static func combined(_ batches: [Self], now: Date, weekly: WeeklyUsage?) throws -> Snapshot {
        var seen = [String:Int]()
        var snapshot = Snapshot(date: now, weekly: weekly)
        let floor = now.addingTimeInterval(-135 * 86400)
        for batch in batches.sorted(by: { $0.device.uuidString < $1.device.uuidString }) {
            if batch.partial { snapshot.issues += 1 }
            for event in try batch.events() where event.date >= floor && event.date <= now {
                if let i = seen[event.identity] {
                    snapshot.events[i].fillDetails(from:event)
                } else {
                    seen[event.identity] = snapshot.events.count
                    snapshot.events.append(event)
                }
            }
        }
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
    var hosting: Bool { id == primary }
    var calendar: Calendar {
        var calendar = Calendar.billing
        calendar.timeZone = TimeZone(identifier: zone) ?? .current
        return calendar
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
    let folder: URL
    static var standard: Self {
        Self(folder: FileManager.default.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0]
             .appendingPathComponent("Cost Lens/Local Sync", isDirectory:true))
    }
    private var file: URL { folder.appendingPathComponent("devices-v1.plist") }
    private func checkFolder() throws {
        let attributes = try? FileManager.default.attributesOfItem(atPath:folder.path)
        if let attributes, attributes[.type] as? FileAttributeType != .typeDirectory { throw SyncFailure.storage }
    }
    func load() throws -> SyncState? {
        try checkFolder()
        guard FileManager.default.fileExists(atPath:file.path) else { return nil }
        let state = try PropertyListDecoder().decode(SyncState.self, from:Data(contentsOf:file))
        try state.validate()
        return state
    }
    func save(_ state: SyncState?) throws {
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
