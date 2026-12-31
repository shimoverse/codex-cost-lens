import Foundation

// The numeric values also travel between paired Macs. Keep them stable.
enum ReasoningEffort: UInt8, CaseIterable {
    case off = 1, minimal = 2, low = 3, medium = 4, high = 5, xhigh = 6, max = 7, unreported = 0

    init(_ name: String?) {
        switch name?.lowercased() {
        case "none": self = .off
        case "minimal": self = .minimal
        case "low": self = .low
        case "medium": self = .medium
        case "high": self = .high
        case "xhigh", "extra_high", "extra-high", "extra high": self = .xhigh
        case "max": self = .max
        default: self = .unreported
        }
    }
    var title: String {
        switch self {
        case .off: "None"
        case .minimal: "Minimal"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "Extra High"
        case .max: "Max"
        case .unreported: "Other"
        }
    }
}

struct EffortUsage {
    var requests = 0, reported = 0
    var total = 0.0, reasoningTokens = 0.0, reasoningCost = 0.0
    mutating func add(_ bill: TokenBill, reasoning: Int?) {
        requests += 1
        total += bill.total
        guard let reasoning else { return }
        reported += 1
        reasoningTokens += Double(reasoning)
        // A share of the output line, priced at this request's model and context tier.
        reasoningCost += Double(reasoning) * bill.output.rate / 1e6
    }
}

// USD per million input, cached input and output tokens, Standard, 2026-12-14.
// Source: https://developers.openai.com/api/docs/models/{model-id}
let prices: [String: (Double, Double, Double)] = [
    "gpt-5.6-luna": (0.20,0.02,1.2), "gpt-5.6-terra": (2,0.2,12), "gpt-5.6-sol": (5,0.5,30),
    "gpt-6-luna": (0.10,0.01,0.5), "gpt-6-sol": (2,0.2,10), "gpt-6-astra": (10,1,50),
    "gpt-6.1-sol": (2,0.10,10), "gpt-6.1-terra": (1,0.05,5),
    "gpt-6.2-sol": (2,0.10,10), "gpt-6.2-astra": (8,0.40,40), "gpt-6.3-astra": (8,0.40,40)
]

// Fast rates are a separate table. Check both against OpenAI's published
// prices even when the relationship between the two looks predictable.
let fastPrices: [String: (Double, Double, Double)] = [
    "gpt-5.6-luna": (0.40,0.04,2.4), "gpt-5.6-terra": (4,0.4,24), "gpt-5.6-sol": (10,1,60),
    "gpt-6-luna": (0.20,0.02,1), "gpt-6-sol": (4,0.4,20), "gpt-6-astra": (20,2,100),
    "gpt-6.1-sol": (4,0.20,20), "gpt-6.1-terra": (2,0.10,10),
    "gpt-6.2-sol": (4,0.20,20), "gpt-6.2-astra": (16,0.80,80), "gpt-6.3-astra": (16,0.80,80)
]

// Stable codes for paired Macs. Only an explicit response or served tier
// identifies delivery. A Fast request can be served at Standard rates.
enum ServedSpeed: UInt8 {
    case unknown = 0, standard = 1, fast = 2, conflict = 3

    func merging(_ other: Self) -> Self {
        if self == .unknown { return other }
        return other == .unknown || other == self ? self : .conflict
    }

    private enum Keys: CodingKey {
        case served_service_tier, response, service_tier, info, last_token_usage
    }
    fileprivate static func recorded(in decoder: Decoder) -> Self {
        typealias Fields = KeyedDecodingContainer<Keys>
        func read(_ fields: Fields, _ key: Keys) -> Self {
            guard fields.contains(key), (try? fields.decodeNil(forKey: key)) != true else { return .unknown }
            switch try? fields.decode(String.self, forKey: key) {
            case "fast", "priority": return .fast
            case "standard", "default": return .standard
            default: return .conflict
            }
        }
        func speed(_ fields: Fields) -> Self {
            let served = read(fields, .served_service_tier)
            guard let response = try? fields.nestedContainer(keyedBy: Keys.self, forKey: .response) else { return served }
            return served.merging(read(response, .service_tier))
        }
        guard let payload = try? decoder.container(keyedBy: Keys.self) else { return .unknown }
        var result = speed(payload)
        if let info = try? payload.nestedContainer(keyedBy: Keys.self, forKey: .info) {
            result = result.merging(speed(info))
            if let last = try? info.nestedContainer(keyedBy: Keys.self, forKey: .last_token_usage) {
                result = result.merging(speed(last))
            }
        }
        return result
    }
}

// One line of the receipt per model and context tier. The same calculation
// powers both the detailed breakdown and the period total.
struct TokenBill {
    struct Line {
        let rate: Double
        var tokens = 0.0
        var cost: Double { tokens * rate / 1e6 }
    }
    let model: String
    let long: Bool
    let speed: ServedSpeed
    var input, reads, writes, output: Line
    var requests = 1
    var total: Double { input.cost + reads.cost + writes.cost + output.cost }
    var key: String { model + (long ? " · Long" : "") + (speed == .fast ? " · Fast" : "") }

    mutating func merge(_ other: Self) {
        input.tokens += other.input.tokens
        reads.tokens += other.reads.tokens
        writes.tokens += other.writes.tokens
        output.tokens += other.output.tokens
        requests += other.requests
    }
}

struct Counts: Codable, Hashable {
    let input_tokens: Int
    let cached_input_tokens: Int?
    let cache_write_input_tokens: Int?
    let output_tokens: Int
    let total_tokens: Int?

    // Archived copies and status replays can omit a zero write count or
    // a redundant total. Normalize only for local counting and replay checks.
    // Never invent a missing cache-read count or replace a conflicting total.
    var normalized: Self {
        guard cache_write_input_tokens == nil || total_tokens == nil else { return self }
        let (sum, overflow) = input_tokens.addingReportingOverflow(output_tokens)
        let computed = !overflow && input_tokens >= 0 && output_tokens >= 0 ? sum : nil
        return Counts(input_tokens: input_tokens, cached_input_tokens: cached_input_tokens,
                      cache_write_input_tokens: cache_write_input_tokens ?? 0, output_tokens: output_tokens,
                      total_tokens: total_tokens ?? computed)
    }

    func estimate(_ model: String) -> Double? { bill(model)?.total }
    func bill(_ model: String, speed: ServedSpeed = .standard) -> TokenBill? {
        let writes = cache_write_input_tokens ?? 0
        let (sum, overflow) = input_tokens.addingReportingOverflow(output_tokens)
        let table = speed == .fast ? fastPrices : prices
        guard let (i,c,o) = table[model], let cached = cached_input_tokens,
              cached >= 0, writes >= 0, cached <= input_tokens, writes <= input_tokens - cached,
              output_tokens >= 0, !overflow, total_tokens == nil || total_tokens == sum else { return nil }
        let long = input_tokens > 272_000
        let factor = long ? 2.0 : 1.0
        // Output includes reasoning. Cache writes assume 30-minute retention.
        return TokenBill(model: model, long: long, speed: speed == .fast ? .fast : .standard,
            input: .init(rate: i * factor, tokens: Double(input_tokens - cached - writes)),
            reads: .init(rate: c * factor, tokens: Double(cached)),
            writes: .init(rate: i * factor * 1.25, tokens: Double(writes)),
            output: .init(rate: o * (long ? 1.5 : 1), tokens: Double(output_tokens)))
    }
}
struct WeeklyUsage: Equatable {
    let used:Double, recorded:Date, resets:Date
    var remaining:Double {100-used}
    func valid(at now:Date)->Bool {recorded<=now && now<resets}
}
private struct RateLimits: Decodable {
    struct Window: Decodable {
        let used_percent:Double?
        let window_minutes:Int?
        let resets_at:Double?
    }
    let limit_id:String?,primary:Window?,secondary:Window?,plan_type:String?
    func weekly(at date:Date) -> WeeklyUsage? {
        guard limit_id == "codex" else {return nil}
        for window in [primary,secondary].compactMap({$0}) where window.window_minutes == 10080 {
            guard let percent=window.used_percent,(0...100).contains(percent),
                  let reset=window.resets_at,reset>date.timeIntervalSince1970,
                  reset-date.timeIntervalSince1970<=8*86400 else {continue}
            return WeeklyUsage(used:percent, recorded:date, resets:Date(timeIntervalSince1970:reset))
        }
        return nil
    }
}
// Local only. The message body, attachments and identifiers never enter a snapshot.
struct MessageEvent: Equatable {
    enum Kind: Int { case prompt, reply }
    let date: Date, kind: Kind
    var owner: String?
}

// Only hashed identifiers are cached. A turn key is scoped to the workspace
// and direction so repeated item IDs in different turns remain independent.
private struct MessageKey: Hashable {
    let turn: String?
    let identity: String
    let completedItem: Bool
}

// Codex persists a legacy message event or a completed item. Do not count
// response_item copies, progress updates, tool results or model requests.
private struct MessageHeader {
    let kind: MessageEvent.Kind
    let id, turn: String?
    let completedItem: Bool
    private enum Key: CodingKey { case item, type, id, turn_id, phase, client_id, message, content }

    init?(_ type: String?, from decoder: Decoder) throws {
        guard type == "user_message" || type == "agent_message" || type == "item_completed" else { return nil }
        let fields = try decoder.container(keyedBy: Key.self)
        turn = try fields.decodeIfPresent(String.self, forKey: .turn_id)
        completedItem = type == "item_completed"
        if completedItem {
            let item = try fields.nestedContainer(keyedBy: Key.self, forKey: .item)
            var content = try item.nestedUnkeyedContainer(forKey: .content)
            _ = try content.nestedContainer(keyedBy: Key.self)
            switch try item.decode(String.self, forKey: .type) {
            case "UserMessage": kind = .prompt
            case "AgentMessage" where try item.decode(String.self, forKey: .phase) == "final_answer": kind = .reply
            default: return nil
            }
            id = try item.decodeIfPresent(String.self, forKey: .id)
        } else {
            // Reject non-string JSON values without decoding the prompt or reply.
            guard try !fields.decodeNil(forKey: .message),
                  (try? fields.decode(Bool.self, forKey: .message)) == nil,
                  (try? fields.decode(Double.self, forKey: .message)) == nil,
                  (try? fields.nestedUnkeyedContainer(forKey: .message)) == nil,
                  (try? fields.nestedContainer(keyedBy: Key.self, forKey: .message)) == nil else { return nil }
            if type == "user_message" {
                kind = .prompt
            } else {
                guard try fields.decode(String.self, forKey: .phase) == "final_answer" else { return nil }
                kind = .reply
            }
            id = try fields.decodeIfPresent(String.self, forKey: .client_id)
        }
        if let id, id.isEmpty || id.utf8.count > 512 || id.contains("\0") { return nil }
    }
}

private struct Record: Decodable {
    let timestamp:String, type:String, payload: Payload
    struct Payload: Decodable {
        let model:String?, type:String?, info: Info?, limits:RateLimits?
        let effort: ReasoningEffort?
        let speed: ServedSpeed
        let routed: Bool
        let message: MessageHeader?
        enum CodingKeys:String,CodingKey { case model,type,info,rate_limits,effort,reasoning_effort,model_provider,provider }
        init(from decoder:Decoder) throws {
            let fields=try decoder.container(keyedBy:CodingKeys.self)
            model=try fields.decodeIfPresent(String.self,forKey:.model)
            type=try fields.decodeIfPresent(String.self,forKey:.type)
            message = try? MessageHeader(type, from: decoder)
            func openRouter(_ key: CodingKeys) -> Bool {
                guard let value = try? fields.decode(String.self, forKey: key) else { return false }
                return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "openrouter"
            }
            routed = openRouter(.model_provider) || openRouter(.provider)
            speed = type == "token_count" ? ServedSpeed.recorded(in: decoder) : .unknown
            info=try fields.decodeIfPresent(Info.self,forKey:.info)
            let key: CodingKeys = fields.contains(.effort) ? .effort : .reasoning_effort
            effort = fields.contains(key) ? ReasoningEffort(try? fields.decode(String.self, forKey: key)) : nil
            // A change in the quota format must never drop the underlying token counts.
            limits=try? fields.decode(RateLimits.self,forKey:.rate_limits)
        }
    }
    struct Info: Decodable {
        let total_token_usage: Counts?, last_token_usage: Counts?, reasoning: Int?
        enum Keys: CodingKey { case total_token_usage, last_token_usage, reasoning_output_tokens }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            total_token_usage = try fields.decodeIfPresent(Counts.self, forKey: .total_token_usage)
            last_token_usage = try fields.decodeIfPresent(Counts.self, forKey: .last_token_usage)?.normalized
            // An optional breakdown must never invalidate an otherwise priceable request.
            let last = try? fields.nestedContainer(keyedBy: Keys.self, forKey: .last_token_usage)
            reasoning = try? last?.decode(Int.self, forKey: .reasoning_output_tokens)
        }
    }
}
private struct Metadata: Decodable {
    struct Identity: Decodable {
        let type: String
        let id: String?
        enum Key: CodingKey { case type, payload, id }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            type = try fields.decode(String.self, forKey: .type)
            id = try? fields.nestedContainer(keyedBy: Key.self, forKey: .payload).decode(String.self, forKey: .id)
        }
    }
    struct Source: Decodable {
        let creator_user_id, creator_account_id, model_provider, id, session_id, turn_id: String?
        let cwd, parent, fork: String?
        // Older rollouts omit this flag. An explicit false, null or malformed
        // flag must never fall back to the legacy path.
        let eligible: Bool
        let userFacing: Bool
        enum Keys: String, CodingKey {
            case creator_user_id, creator_account_id, model_provider, id, session_id, turn_id, account_scoped
            case cwd, source, subagent, `internal`, thread_spawn, thread_source, parent_thread_id, forked_from_id
        }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            creator_user_id = try fields.decodeIfPresent(String.self, forKey: .creator_user_id)
            creator_account_id = try fields.decodeIfPresent(String.self, forKey: .creator_account_id)
            model_provider = try fields.decodeIfPresent(String.self, forKey: .model_provider)
            id = try fields.decodeIfPresent(String.self, forKey: .id)
            session_id = try fields.decodeIfPresent(String.self, forKey: .session_id)
            turn_id = try fields.decodeIfPresent(String.self, forKey: .turn_id)
            eligible = fields.contains(.account_scoped) ? try fields.decode(Bool.self, forKey: .account_scoped) : true
            // Broken optional display metadata must never invalidate a price or owner.
            cwd = try? fields.decode(String.self, forKey: .cwd)
            fork = try? fields.decode(String.self, forKey: .forked_from_id)
            let source = try? fields.nestedContainer(keyedBy: Keys.self, forKey: .source)
            let spawn = try? source?.nestedContainer(keyedBy: Keys.self, forKey: .subagent)
                .nestedContainer(keyedBy: Keys.self, forKey: .thread_spawn)
            let spawnedBy = try? spawn?.decode(String.self, forKey: .parent_thread_id)
            let relation = try? fields.decode(String.self, forKey: .parent_thread_id)
            let thread = try? fields.decode(String.self, forKey: .thread_source)
            let noThread = !fields.contains(.thread_source) || (try? fields.decodeNil(forKey: .thread_source)) == true
            userFacing = (noThread || thread == "user") &&
                source?.contains(.subagent) != true && source?.contains(.internal) != true &&
                (try? fields.decode(String.self, forKey: .source)) != "subagent"
            if let spawnedBy {
                parent = relation == nil || relation == spawnedBy ? spawnedBy : nil
            } else {
                parent = thread == "subagent" ? relation : nil
            }
        }
    }
    let payload: Source
}
enum ToolKind: UInt8 { case search = 1, image = 2 }
struct ToolEvent: Hashable {
    let date: Date, kind: ToolKind, identity: String, owner: String?
}

// Only decode the fields needed to count completed actions. No query, image,
// prompt, result or raw tool identifier is retained in the snapshot.
private struct ToolReceipt: Decodable {
    struct Payload: Decodable {
        let kind: ToolKind?, id: String?
        private enum Key: CodingKey { case type, status, id, call_id, generation_id, action }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            guard try fields.decode(String.self, forKey: .status) == "completed" else {
                kind = nil; id = nil; return
            }
            switch try fields.decode(String.self, forKey: .type) {
            case "web_search_call":
                let action = try fields.nestedContainer(keyedBy: Key.self, forKey: .action)
                kind = try action.decode(String.self, forKey: .type) == "search" ? .search : nil
            case "image_generation_call": kind = .image
            default: kind = nil
            }
            id = try fields.decodeIfPresent(String.self, forKey: .id)
                ?? fields.decodeIfPresent(String.self, forKey: .call_id)
                ?? (kind == .image ? fields.decodeIfPresent(String.self, forKey: .generation_id) : nil)
        }
    }
    let payload: Payload

    func event(at date: Date, owner: String) -> ToolEvent? {
        guard let kind = payload.kind, let id = payload.id,
              id.utf8.count <= 512, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !id.contains("\0") else { return nil }
        return ToolEvent(date: date, kind: kind, identity: digest("\(owner)|\(kind.rawValue)|\(id)"), owner: owner)
    }
}

struct Event: Hashable {
    let date:Date, model:String, counts:Counts, cumulative:Int
    var identity = ""
    var hermes = false
    var owner: String? = nil
    var effort: ReasoningEffort = .unreported
    var reasoningTokens: Int? = nil
    // For a legacy record, retain its original identity for older peers while
    // using the reconstructed total to recognize local copies with full counts.
    var localIdentity: String? = nil
    var speed: ServedSpeed = .unknown
    var validReasoning: Int? {
        guard let n = reasoningTokens, n >= 0, n <= counts.output_tokens else { return nil }
        return n
    }
    // Optional details can differ between two copies of the same request.
    var billingKey: Self {
        var key = self
        key.identity = localIdentity ?? identity
        key.localIdentity = nil
        key.effort = .unreported
        key.reasoningTokens = nil
        key.speed = .unknown
        return key
    }
    mutating func fillDetails(from other: Self) {
        guard model == other.model, counts == other.counts, hermes == other.hermes else { return }
        if localIdentity == nil, let key = other.localIdentity {
            identity = other.identity
            localIdentity = key
        }
        if effort == .unreported { effort = other.effort }
        if validReasoning == nil { reasoningTokens = other.validReasoning }
        speed = speed.merging(other.speed)
    }
}
private final class Reader {
    let json=JSONDecoder()
    let frac=ISO8601DateFormatter(), plain=ISO8601DateFormatter()
    let floor:Date
    var events=[Event](), model="unknown", previous:Counts?, issue=false
    var chats = ChatLog()
    var tools = [ToolEvent]()
    var messages = [MessageKey: MessageEvent]()
    private var agentFile: Bool?
    private var allowMessages = false
    private var promptDates = [Date: Int]()
    var latest:WeeklyUsage?
    var weeklyObserver: ((WeeklyUsage, String?, String?) -> Void)?
    private var legacyAccount = false
    var owner: String?
    var session = "", turn = ""
    private var routedSession = false, routedTurn = false
    var effort = ReasoningEffort.unreported
    private struct Counter: Hashable { let turn: String, value: Counts }
    private enum Occurrence { case skipped, recorded(Int) }
    private var seen = [Counter: Occurrence]()
    init(_ cutoff:Date) {floor=cutoff; frac.formatOptions=[.withInternetDateTime,.withFractionalSeconds]}
    private func record(_ message: MessageHeader, timestamp: String) {
        guard allowMessages, model != "codex-auto-review",
              let date = frac.date(from: timestamp) ?? plain.date(from: timestamp), date >= floor else { return }
        let origin = message.turn ?? turn
        guard origin.utf8.count <= 512, !origin.contains("\0") else { return }
        let key: String
        if let id = message.id {
            key = "item\0\(id)"
        } else if !origin.isEmpty {
            // Forks can rewrite timestamps. Keep each prompt's position within
            // its original turn, including follow-up instructions mid-turn.
            if message.kind == .prompt, promptDates[date] == nil { promptDates[date] = promptDates.count }
            key = "turn\0\(origin)\0\(message.kind == .prompt ? promptDates[date] ?? 0 : 0)"
        } else {
            guard !session.isEmpty else { return }
            key = "session\0\(session)\0\(timestamp)"
        }
        let group = "\(owner ?? "")\0\(message.kind.rawValue)\0"
        let identity = MessageKey(turn: origin.isEmpty ? nil : digest(group + origin),
                                  identity: digest(group + key), completedItem: message.completedItem)
        if date < (messages[identity]?.date ?? .distantFuture) {
            messages[identity] = MessageEvent(date: date, kind: message.kind, owner: owner)
        }
    }

    func parse(_ bytes:UnsafePointer<UInt8>,_ n:Int) {
        let data=Data(bytesNoCopy:UnsafeMutableRawPointer(mutating:bytes), count:n, deallocator:.none)
        guard let r=try? json.decode(Record.self, from:data) else {
            if let record = try? json.decode(Metadata.Identity.self, from: data), record.type == "session_meta" {
                chats.start(id: nil, owner: nil, cwd: nil, parent: nil, fork: nil)
                if let id = record.id { chats.blockTitle(id) }
                owner = nil
                legacyAccount = false
                allowMessages = false
                session = ""
                turn = ""
                model = "unknown"
                effort = .unreported
                previous = nil
                seen.removeAll()
            }
            issue = true
            return
        }
        if r.type=="session_meta" {
            routedSession = r.payload.routed
            routedTurn = false
            effort = .unreported
            seen.removeAll()
            previous = nil
            turn = ""
            model = "unknown"
            let source = try? json.decode(Metadata.self, from:data).payload
            session = source?.id ?? source?.session_id ?? ""
            // A spawned agent can replay a parent's header before its own
            // instructions. Reject the whole agent file, even after replay.
            if agentFile == nil { agentFile = source?.userFacing == false }
            allowMessages = agentFile == false && source?.userFacing == true &&
                source?.model_provider == "openai" && source?.eligible == true
            promptDates.removeAll()
            if source?.model_provider == "openai", source?.eligible == true {
                owner = syncScope(source?.creator_user_id, source?.creator_account_id)
            } else { owner = nil }
            legacyAccount = source?.model_provider == "openai" && source?.eligible == true &&
                source?.creator_user_id == nil && source?.creator_account_id == nil
            if weeklyObserver != nil { return }
            chats.start(id: source?.id, owner: owner, cwd: source?.cwd, parent: source?.parent, fork: source?.fork)
            if source == nil, let id = try? json.decode(Metadata.Identity.self, from: data).id {
                chats.blockTitle(id)
            }
            return
        }
        // Local-only scans also price unscoped logs. Reject OpenRouter even
        // when the model has a supported OpenAI name.
        if r.type == "turn_context" { routedTurn = r.payload.routed }
        guard !routedSession, !routedTurn, !r.payload.routed else { return }
        if let weeklyObserver {
            if r.type == "event_msg", r.payload.type == "token_count", owner != nil || legacyAccount,
               let date = frac.date(from: r.timestamp) ?? plain.date(from: r.timestamp),
               let reading = r.payload.limits?.weekly(at: date) {
                weeklyObserver(reading, owner, r.payload.limits?.plan_type)
            }
            return
        }
        if r.type == "response_item" {
            guard let owner, let date = frac.date(from: r.timestamp) ?? plain.date(from: r.timestamp),
                  date >= floor, let receipt = try? json.decode(ToolReceipt.self, from: data),
                  let tool = receipt.event(at: date, owner: owner) else { return }
            tools.append(tool)
            return
        }
        if r.type=="turn_context" {
            model=r.payload.model ?? "unknown"
            effort = r.payload.effort ?? .unreported
            let context = try? json.decode(Metadata.self, from:data).payload
            if turn != context?.turn_id { promptDates.removeAll() }
            turn = context?.turn_id ?? ""
            chats.context(context?.cwd)
            return
        }
        guard r.type == "event_msg" else { return }
        if let message = r.payload.message {
            record(message, timestamp: r.timestamp)
            return
        }
        guard r.payload.type == "token_count" else { return }
        guard let date=frac.date(from:r.timestamp) ?? plain.date(from:r.timestamp) else {issue=true;return}
        if let reading=r.payload.limits?.weekly(at:date),reading.valid(at:Date()),
           reading.recorded >= (latest?.recorded ?? .distantPast) { latest=reading }
        guard let info=r.payload.info else{return}
        guard let raw=info.total_token_usage, let last=info.last_token_usage else {issue=true;return}
        let total = raw.normalized
        let counter = Counter(turn: turn, value: total)
        let name = r.payload.model ?? model
        if let prior = seen[counter] {
            if case let .recorded(i) = prior, events[i].model == name, events[i].counts == last {
                events[i].speed = events[i].speed.merging(r.payload.speed)
            }
            return
        }
        guard total != previous else {return}
        seen[counter] = .skipped
        if let before = previous?.total_tokens, let after = total.total_tokens,
           let increment = last.total_tokens, before >= 0, after >= 0, after - before != increment {
            // Lost events and counter resets are indistinguishable. Price only
            // the reported request, never a fabricated cumulative delta.
            issue = true
        }
        previous=total
        guard date>=floor, name != "codex-auto-review", last.input_tokens>0 || last.output_tokens>0 else{return}
        let cumulative = total.total_tokens ?? total.input_tokens
        // A copied rollout keeps the original turn. Independent, equal-size calls must survive.
        let origin = turn.isEmpty ? session : turn
        let wireCount = raw.total_tokens ?? raw.input_tokens
        let id = origin.isEmpty ? "" : digest("\(origin)|\(r.timestamp)|\(wireCount)")
        let localID = origin.isEmpty || wireCount == cumulative ? nil : digest("\(origin)|\(r.timestamp)|\(cumulative)")
        seen[counter] = .recorded(events.count)
        chats.recordRequest()
        events.append(Event(date:date,model:name,counts:last,cumulative:cumulative,identity:id,owner:owner,
                            effort:r.payload.effort ?? effort, reasoningTokens:info.reasoning, localIdentity:localID,
                            speed:r.payload.speed))
    }
    func read(_ file:URL) {
        let ptr=Unmanaged.passUnretained(self).toOpaque()
        let status=usage_read(file.path, file.pathExtension=="zst" ? 1:0,ptr) { ctx,buf,n in
            if let ctx=ctx, let buf=buf {Unmanaged<Reader>.fromOpaque(ctx).takeUnretainedValue().parse(buf,n)}
        }
        if status != 0 {issue=true}
    }
}

// Explicit, local import only. The regular cost scan still keeps just its
// latest reading. Old files without an account stay in a separate timeline.
func readWeeklyHistory(_ file: URL, observe: @escaping (WeeklyUsage, String?, String?) -> Void) -> Bool {
    let reader = Reader(.distantPast)
    reader.weeklyObserver = observe
    reader.read(file)
    return !reader.issue
}

// A recorded token is counted once, including cache and reasoning within
// input and output. History contributes only the unmatched account tokens.
struct DailyCost: Identifiable {
    let date: Date
    var id: Date { date }
    var requests = 0
    var prompts = 0, replies = 0
    var models = [String: Double]()
    var recordedCost = 0.0, estimatedCost = 0.0
    var recordedTokens: Int64 = 0, estimatedTokens: Int64 = 0
    var total: Double { recordedCost + estimatedCost }
    var hasEstimate: Bool { estimatedTokens > 0 }
    var tokens: Int64 { recordedTokens + min(Int64.max - recordedTokens, estimatedTokens) }

    mutating func add(_ bill: TokenBill, tokens: Int64) {
        requests += 1
        recordedCost += bill.total
        models[bill.model, default: 0] += bill.total
        // Even valid individual counts from a malformed log can overflow a day.
        recordedTokens += min(Int64.max - recordedTokens, tokens)
    }
}

struct Period: Identifiable {
    let from:Date,to:Date
    var calendar: Calendar = .billing
    var id:Date {from}
    var total=0.0, requests=0, unknown=0
    var standardTotal = 0.0, fastTotal = 0.0, confirmedFast = 0
    var searchCount = 0, imageCount = 0
    var bills = [String:TokenBill]()
    var efforts = [ReasoningEffort:EffortUsage]()
    var models = [String: Double]()
    private(set) var recordedDays = [Date: DailyCost]()
    var active: Dictionary<Date, DailyCost>.Keys { recordedDays.keys }
    // A prompt may arrive before its first priced request, even on another day.
    var messageDays = [Date: (prompts: Int, replies: Int)]()
    var prompts: Int { messageDays.values.reduce(0) { $0 + $1.prompts } }
    var replies: Int { messageDays.values.reduce(0) { $0 + $1.replies } }
    var work = WorkBreakdown()
    var hermesRequests = 0, hermesCost = 0.0
    var unmatchedRequests: Int { requests - work.requests - hermesRequests }
    var unmatchedCost: Double { max(0, total - work.total - hermesCost) }
    // Recorded-only fields remain the source for model, effort and Fast comparisons.
    var available:Bool {requests>0}
    var history: HistoryEstimate?
    var estimateTotal: Double { total + (history?.cost ?? 0) }
    var hasEstimate: Bool { available || history != nil }

    // Keep gaps visible and step in the billing calendar, including short
    // and long days. No extra scan or repricing is needed to change dates.
    var dailyCosts: [DailyCost] {
        var days = [DailyCost]()
        var day = calendar.startOfDay(for: from)
        while day < to {
            var point = recordedDays[day] ?? DailyCost(date: day)
            if let messages = messageDays[day] {
                point.prompts = messages.prompts
                point.replies = messages.replies
            }
            if let history, let tokens = history.tokensByDay[day] {
                point.estimatedTokens = tokens
                point.estimatedCost = history.cost(for: tokens)
            }
            days.append(point)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return days
    }

    mutating func add(_ event:Event, calendar:Calendar, chat: ChatLabel? = nil) {
        guard event.date >= from && event.date < to else { return }
        let standard = event.counts.bill(event.model)
        let fast = standard.map { event.counts.bill(event.model, speed: .fast) ?? $0 }
        let day = standard == nil ? nil : calendar.startOfDay(for: event.date)
        add(event, day: day, standard: standard, fast: fast, chat: chat)
    }

    fileprivate mutating func add(_ event: Event, day: Date?, standard: TokenBill?, fast: TokenBill?,
                                  chat: ChatLabel? = nil) {
        guard event.date >= from && event.date < to else { return }
        guard let standard, let fast, let day else { unknown += 1; return }
        standardTotal += standard.total
        fastTotal += fast.total
        let bill = event.speed == .fast ? fast : standard
        if event.hermes {
            hermesRequests += 1
            hermesCost += bill.total
        } else if let chat { work.add(chat, amount: bill.total, at: event.date) }
        if bill.speed == .fast { confirmedFast += 1 }
        // Counts.bill already validated this sum and excluded unsupported models.
        let tokens = Int64(event.counts.input_tokens + event.counts.output_tokens)
        recordedDays[day, default: DailyCost(date: day)].add(bill, tokens: tokens)
        total+=bill.total;requests+=1;models[event.model,default:0]+=bill.total
        efforts[event.effort, default: EffortUsage()].add(bill, reasoning:event.validReasoning)
        let key = bill.key
        if bills[key] == nil { bills[key] = bill }
        else { bills[key]?.merge(bill) }
    }
}

// Reuse resolved calendar-day intervals across large sorted or multi-Mac scans
// instead of querying ICU time zone transitions for every individual event.
struct DayBuckets {
    let calendar: Calendar
    private var current: DateInterval?
    private var intervals = [DateInterval]()

    init(_ calendar: Calendar) { self.calendar = calendar }

    mutating func startOfDay(for date: Date) -> Date {
        if let current, date >= current.start && date < current.end { return current.start }
        var low = 0, high = intervals.count
        while low < high {
            let mid = (low + high) / 2
            if intervals[mid].end <= date { low = mid + 1 }
            else if intervals[mid].start > date { high = mid }
            else {
                current = intervals[mid]
                return intervals[mid].start
            }
        }
        let start = calendar.startOfDay(for: date)
        if let interval = calendar.dateInterval(of: .day, for: date),
           interval.start == start, date >= interval.start, date < interval.end {
            intervals.insert(interval, at: low)
            current = interval
        }
        return start
    }
}

struct Snapshot {
    var events=[Event](), issues=0, files=0
    var date=Date()
    var weekly:WeeklyUsage?
    var tools = [ToolEvent]()
    // Local annotations only. Billing identity and the sync payload stay unchanged.
    var chatLabels = [Event: ChatLabel]()
    // Session totals can overlap Codex. Never turn them into priced requests.
    var openClaw: [OpenClawDay] = []
    var messages = [MessageEvent]()
    var contentID = UUID()

    // Mac-only mode has no account identity. Online, never surface another
    // signed-in person's attributed requests while verifying a switch.
    func localView(online: Bool, scope: String?) -> Snapshot {
        guard online else { return self }
        var view = self
        view.events.removeAll { !$0.hermes && ($0.owner == nil || $0.owner != scope) }
        view.tools.removeAll { $0.owner == nil || $0.owner != scope }
        view.messages.removeAll { $0.owner == nil || $0.owner != scope }
        if scope == nil {
            view.chatLabels.removeAll()
        } else if chatLabels.keys.contains(where: { $0.owner != scope }) {
            view.chatLabels = chatLabels.filter { $0.key.owner == scope }
        }
        return view
    }
    func windows(_ day:Int, calendar cal:Calendar = .billing, throughToday: Bool = false, includeArchive: Bool = false) -> [Period] {
        let today=cal.startOfDay(for:date)
        // A DST transition can make the first instant of a day 01:00. Do
        // not carry that time into the boundaries of other calendar days.
        func start(_ day: Date, offset: Int) -> Date {
            cal.startOfDay(for: cal.date(byAdding: .day, value: offset, to: day)!)
        }
        let month=cal.dateInterval(of:.month,for:today)!.start
        func boundary(_ offset:Int)->Date {
            let m=cal.date(byAdding:.month,value:offset,to:month)!
            let d=min(max(1,day),cal.range(of:.day,in:.month,for:m)!.count)
            return start(m, offset: d-1)
        }
        let offset=boundary(0)>today ? -1:0
        let tomorrow = start(today, offset: 1)
        // Setup previews the full contract month. All usage screens share
        // the elapsed part only, including the selected export dates.
        var result = (0...3).map { index in
            let end = throughToday && index == 0 ? tomorrow : boundary(offset-index+1)
            return Period(from:boundary(offset-index),to:end,calendar:cal)
        }
        result.append(Period(from:start(today, offset: -29),to:tomorrow,calendar:cal))
        result.append(Period(from:today,to:tomorrow,calendar:cal))
        // The dashboard may request one extra range. Never sum the overlapping menu periods.
        if includeArchive { result.append(Period(from:start(today, offset: -134),to:tomorrow,calendar:cal)) }
        let earliest = result.map(\.from).min() ?? .distantFuture
        let maxTo = result.map(\.to).max() ?? .distantPast
        var days = DayBuckets(cal)
        for event in events where event.date >= earliest && event.date < maxTo && event.date <= date {
            let standard = event.counts.bill(event.model)
            let fast = standard.map { event.counts.bill(event.model, speed: .fast) ?? $0 }
            let day = standard == nil ? nil : days.startOfDay(for: event.date)
            let chat = standard == nil || event.hermes || chatLabels.isEmpty ? nil : chatLabels[event.billingKey]
            for j in result.indices where event.date >= result[j].from && event.date < result[j].to {
                result[j].add(event, day: day, standard: standard, fast: fast, chat: chat)
            }
        }
        var formattedDates = [Date: String]()
        for j in result.indices { result[j].work.finish(calendar: cal, formattedDates: &formattedDates) }
        for message in messages where message.date >= earliest && message.date < maxTo && message.date <= date {
            let day = days.startOfDay(for: message.date)
            for j in result.indices where message.date >= result[j].from && message.date < result[j].to {
                switch message.kind {
                case .prompt: result[j].messageDays[day, default: (0, 0)].prompts += 1
                case .reply: result[j].messageDays[day, default: (0, 0)].replies += 1
                }
            }
        }
        // Counts support the comparison only. Search content may already be in
        // the token bill, and a generation ID cannot establish image cost.
        for tool in tools where tool.date >= earliest && tool.date < maxTo && tool.date <= date {
            for j in result.indices where tool.date >= result[j].from && tool.date < result[j].to {
                switch tool.kind {
                case .search: result[j].searchCount += 1
                case .image: result[j].imageCount += 1
                }
            }
        }
        return result
    }
}

// Accessed only on the serial scan queue. The in-memory index is discarded on quit.
final class Scanner: @unchecked Sendable {
    private let lock = NSLock()
    private struct Entry {
        let mtime:Date, size:Int, events:[Event], tools:[ToolEvent], issue:Bool, weekly:WeeklyUsage?
        let chats: ChatLog, messages: [MessageKey: MessageEvent]
    }
    private struct FileStamp: Equatable {
        let url: URL
        let mtime: Date
        let size: Int
    }
    private struct IndexStamp: Equatable {
        let exists: Bool
        let dev: dev_t
        let ino: ino_t
        let size: off_t
        let sec: Int
        let nsec: Int

        static func read(_ root: URL) -> Self {
            var info = stat()
            let file = root.appendingPathComponent("session_index.jsonl")
            guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                return Self(exists: false, dev: 0, ino: 0, size: 0, sec: 0, nsec: 0)
            }
            return Self(exists: true, dev: info.st_dev, ino: info.st_ino, size: info.st_size,
                        sec: info.st_mtimespec.tv_sec, nsec: info.st_mtimespec.tv_nsec)
        }
    }
    private struct CachedSnapshot {
        let root: URL
        let files: [String: FileStamp]
        let duplicates: Set<String>
        let enumerationErrors: Int
        let index: IndexStamp
        let hasFutureItems: Bool
        let snapshot: Snapshot
    }
    private var cache=[URL:Entry]()
    private var lastScan: CachedSnapshot?
    func scan(root:URL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) -> Snapshot {
        lock.lock(); defer {lock.unlock()}
        let fm=FileManager.default, now=Date()
        let floor=now.addingTimeInterval(-135*86400)
        var files=[String:FileStamp](), errors=0
        var duplicateFiles = Set<String>()
        let keys:Set<URLResourceKey>=[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]
        guard (try? root.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==false else{return Snapshot(issues:1)}
        for name in ["sessions","archived_sessions"] {
            let folder=root.appendingPathComponent(name)
            if !fm.fileExists(atPath:folder.path) && name=="archived_sessions" {continue}
            guard (try? folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==false,
                  let e=fm.enumerator(at:folder,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles],
                                      errorHandler:{ _,_ in errors+=1; return true }) else {errors+=1;continue}
            for case let f as URL in e {
                let n=f.lastPathComponent
                guard n.hasPrefix("rollout-"), n.hasSuffix(".jsonl") || n.hasSuffix(".jsonl.zst") else{continue}
                guard let attrs=try? f.resourceValues(forKeys:keys),attrs.isRegularFile==true,attrs.isSymbolicLink==false,
                      let modified=attrs.contentModificationDate, let size=attrs.fileSize else {errors+=1;continue}
                if modified<floor {continue}
                let id=n.hasSuffix(".zst") ? String(n.dropLast(4)):n
                if files[id] != nil { duplicateFiles.insert(id) }
                if files[id]==nil || n==id {files[id]=FileStamp(url: f, mtime: modified, size: size)}
            }
        }
        let enumerationErrors = errors
        let indexStamp = IndexStamp.read(root)
        if let lastScan, lastScan.root == root, !lastScan.hasFutureItems, now >= lastScan.snapshot.date,
           lastScan.enumerationErrors == enumerationErrors, lastScan.duplicates == duplicateFiles,
           lastScan.index == indexStamp, lastScan.files == files {
            var latestWeekly: WeeklyUsage?
            for entry in cache.values {
                if let reading = entry.weekly, reading.valid(at: now),
                   reading.recorded > (latestWeekly?.recorded ?? .distantPast) {
                    latestWeekly = reading
                }
            }
            var reused = lastScan.snapshot
            reused.date = Date()
            if reused.weekly != latestWeekly {
                reused.weekly = latestWeekly
                reused.contentID = UUID()
            }
            self.lastScan = CachedSnapshot(root: root, files: files, duplicates: duplicateFiles,
                                           enumerationErrors: enumerationErrors, index: indexStamp,
                                           hasFutureItems: false, snapshot: reused)
            return reused
        }
        var used=[URL:Entry](), all=[Event:Event]()
        var chats = ChatCatalog()
        var tools = [String: ToolEvent]()
        var messages = [MessageKey: MessageEvent]()
        var weekly:WeeklyUsage?
        for (fileID, stamp) in files {
            let f = stamp.url, mtime = stamp.mtime, size = stamp.size
            let record:Entry
            if let prior=cache[f],prior.mtime==mtime && prior.size==size {record=prior}
            else {
                let reader=Reader(floor)
                reader.read(f)
                record=Entry(mtime:mtime,size:size,events:reader.events,tools:reader.tools,issue:reader.issue,weekly:reader.latest,
                             chats: reader.chats, messages: reader.messages)
            }
            if let reading=record.weekly,reading.valid(at:now),
               reading.recorded>(weekly?.recorded ?? .distantPast) {weekly=reading}
            used[f]=record
            if record.issue {errors+=1}
            chats.include(record.chats, allowTitles: !duplicateFiles.contains(fileID))
            messages.merge(record.messages) { $0.date <= $1.date ? $0 : $1 }
            for (i, event) in record.events.enumerated() {
                let key = event.billingKey
                chats.attribute(key, to: record.chats.requestIDs[i])
                if all[key] == nil { all[key] = event }
                else { all[key]?.fillDetails(from:event) }
            }
            for tool in record.tools where tool.date < (tools[tool.identity]?.date ?? .distantFuture) {
                tools[tool.identity] = tool
            }
        }
        cache=used
        let ordered=all.values.sorted {
            if $0.date != $1.date {return $0.date < $1.date}
            if $0.model != $1.model {return $0.model < $1.model}
            if $0.cumulative != $1.cumulative {return $0.cumulative < $1.cumulative}
            let a=$0.counts, b=$1.counts
            return [a.input_tokens,a.cached_input_tokens ?? -1,a.cache_write_input_tokens ?? -1,a.output_tokens,a.total_tokens ?? -1]
                .lexicographicallyPrecedes([b.input_tokens,b.cached_input_tokens ?? -1,b.cache_write_input_tokens ?? -1,b.output_tokens,b.total_tokens ?? -1])
        }
        let actions = tools.values.sorted { $0.identity < $1.identity }
        let labels = chats.labels(root: root)
        // A migrated rollout can duplicate an older one in a different
        // format. Prefer the completed items for that turn and role.
        let itemTurns = Set(messages.keys.lazy.filter(\.completedItem).compactMap(\.turn))
        let chatEvents = messages.compactMap { key, event -> MessageEvent? in
            if !key.completedItem, let turn = key.turn, itemTurns.contains(turn) { return nil }
            return event
        }.sorted { $0.date < $1.date }
        let captured = Date()
        let snapshot = Snapshot(events:ordered,issues:errors,files:files.count,date:captured,weekly:weekly,tools:actions,
                                chatLabels:labels,messages:chatEvents)
        let future = (ordered.last?.date ?? .distantPast) > captured ||
            (chatEvents.last?.date ?? .distantPast) > captured ||
            actions.contains { $0.date > captured }
        lastScan = CachedSnapshot(root: root, files: files, duplicates: duplicateFiles,
                                  enumerationErrors: enumerationErrors, index: indexStamp,
                                  hasFutureItems: future, snapshot: snapshot)
        return snapshot
    }
}
