import Foundation
import Combine
import CryptoKit
import Network

private struct Hello: Codable {
    let client, host: UUID
    let pairing: Bool
}
private func scopeProof(_ scope: String, _ salt: Data, _ role: String) -> Data {
    let key = SymmetricKey(data:Data(scope.utf8))
    return Data(HMAC<SHA256>.authenticationCode(for:salt + Data(role.utf8), using:key))
}
private struct Welcome: Codable {
    let challenge: Data
    let owner: Data
    let known: Data?
}
private struct Update: Codable {
    let owner: Data
    let source: SyncBatch
    let known: [UUID:Data]
}
private struct Reply: Codable {
    let plan: Plan?
    let zone: String
    let sources: [SyncBatch]
}

@MainActor final class LocalSync: ObservableObject {
    static let service = "_costlens._tcp"
    @Published private(set) var state: SyncState?
    @Published private(set) var code: String?
    @Published private(set) var expires = Date.distantPast
    @Published private(set) var joining = false
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var scope: String?
    @Published private(set) var combined: Snapshot?
    var changed: (() -> Void)?
    private(set) var id = UUID()
    private let store: SyncStore
    private let discovery: Bool
    private var local: Snapshot?
    private var localPlan: Plan?
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var found = Set<NWBrowser.Result>()
    private var connections = [UUID:NWConnection]()
    private var enrolling = false
    private var attempts = 0
    private var generation = 0
    private var retired = false
    private var joinCode: String?
    private var rendering = 0
    private var validUntil = Date.distantPast
    private var lastExchange = Date.distantPast
    private var expiryTask: Task<Void,Never>?
    private var searchTask: Task<Void,Never>?
    var active: SyncState? {
        guard let state, state.owner == scope, Date() < validUntil else { return nil }
        return state
    }
    var pending: Bool { code != nil || joining }
    var exchanging: Bool { busy || !connections.isEmpty }
    var available: Bool { scope != nil && Date() < validUntil && local != nil }
    var paused: Bool { state != nil && active == nil }

    init(store: SyncStore = .standard, discovery: Bool = true, load: Bool = true) {
        self.store = store
        self.discovery = discovery
        guard load else { return }
        do {
            state = try store.load()
            if let state { id = state.id }
        } catch { notice = "Couldn’t load saved Macs. Check local storage." }
    }

    // Called after a local scan or a live account change. Never forward the combined view.
    func update(scope: String?, snapshot: Snapshot?, plan: Plan?, checked: Date = Date()) {
        guard !retired else { return }
        let changedOwner = self.scope != scope
        if changedOwner { cancel(); stopNetwork(); combined = nil }
        self.scope = scope
        validUntil = checked.addingTimeInterval(300)
        local = snapshot
        localPlan = plan
        guard available, !paused else {
            stopNetwork()
            rendering += 1
            combined = nil
            return
        }
        if var current = active, current.hosting, current.plan != plan {
            current.plan = plan
            do { try commit(current) } catch { notice = "Couldn’t save the updated plan." }
        }
        configureNetwork()
        refreshCombined()
        if Date().timeIntervalSince(lastExchange) >= 45 { syncNow() }
    }

    private func check(_ ticket: Int) throws -> String {
        guard ticket == generation, let scope, available, !paused else { throw SyncFailure.offline }
        return scope
    }

    private func localBatch() async throws -> SyncBatch {
        guard let snapshot = local, let scope else { throw SyncFailure.offline }
        let device = id, include = state?.includeHermes ?? false
        let shareOpenClaw = state?.includeOpenClaw == true
        return try await Task.detached(priority:.utility) {
            try SyncBatch(snapshot, device:device, scope:scope, includeHermes:include, includeOpenClaw:shareOpenClaw)
        }.value
    }

    private func refreshCombined() {
        rendering += 1
        guard let current = active, let snapshot = local else {
            combined = nil
            return
        }
        let token = rendering
        Task {
            do {
                let own = try await localBatch()
                let view = try await Task.detached(priority:.utility) {
                    try SyncBatch.combined([own] + current.sources, local: snapshot, scope: current.owner, device: current.id)
                }.value
                guard rendering == token, active != nil else { return }
                combined = view
                changed?()
            } catch {
                guard rendering == token else { return }
                notice = Self.problem(error)
                combined = nil
                changed?()
            }
        }
    }

    private func commit(_ next: SyncState?) throws {
        guard !retired else { throw SyncFailure.offline }
        do { try store.save(next) } catch { throw SyncFailure.storage }
        state = next
        if let next { id = next.id }
        refreshCombined()
        changed?()
    }

    func includeHermes(_ enabled: Bool) {
        guard var next = active else { return }
        cancel()
        next.includeHermes = enabled
        do { try commit(next); syncNow() } catch { notice = Self.problem(error) }
    }

    func includeOpenClaw(_ enabled: Bool) {
        guard var next = state, (next.includeOpenClaw == true) != enabled,
              !enabled || active != nil else { return }
        cancel()
        next.includeOpenClaw = enabled
        do { try commit(next); syncNow() } catch { notice = Self.problem(error) }
    }

    func forget(_ device: UUID) {
        guard var next = state, next.secrets[device] != nil else { return }
        cancel()
        stopNetwork()
        next.secrets.removeValue(forKey:device)
        next.sources.removeAll { $0.device == device }
        do {
            try commit(next.secrets.isEmpty ? nil : next)
            if state == nil { id = UUID() }
            notice = next.hosting ? "Mac removed." : "Disconnected. Remove this Mac on the primary Mac too."
        } catch { notice = Self.problem(error) }
        configureNetwork()
    }

    func showCode() {
        guard available, !paused, state?.hosting != false, (state?.secrets.count ?? 0) < 5 else { return }
        cancel()
        ProductAnalytics.shared.track(.connection, mode: .code, outcome: .started)
        attempts = 0
        code = String(format:"%06d", Int.random(in:0...999999))
        expires = Date().addingTimeInterval(300)
        configureNetwork()
        expiryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds:300_000_000_000)
            guard !Task.isCancelled else { return }
            self?.cancel(reason: .expired)
            self?.notice = "Code expired. Show a new code to try again."
        }
    }

    func join(_ value: String) {
        let digits = value.filter { !$0.isWhitespace }
        guard available, state == nil, digits.utf8.count == 6,
              digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return }
        cancel()
        ProductAnalytics.shared.track(.connection, mode: .code, outcome: .started)
        joinCode = digits
        joining = true
        configureNetwork()
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds:20_000_000_000)
            guard !Task.isCancelled, let self, joining, !busy else { return }
            cancel(reason: .offline)
            notice = "No Mac found. Show a new code on the same network and allow Local Network access."
        }
    }

    func cancel(reason: ProductAnalytics.Reason? = nil) {
        if pending {
            ProductAnalytics.shared.track(.connection, mode: .code,
                                          outcome: reason == nil ? .cancelled : .failed, reason: reason)
        }
        generation += 1
        expiryTask?.cancel()
        searchTask?.cancel()
        code = nil
        joinCode = nil
        joining = false
        busy = false
        notice = nil
        connections.values.forEach { $0.cancel() }
        configureNetwork()
    }

    // Only after the Google binding is durable. Reject pending handshakes and
    // combined views, even if erasing an obsolete pairing fails on this Mac.
    func retire() throws {
        retired = true
        rendering += 1
        scope = nil
        local = nil
        state = nil
        combined = nil
        cancel()
        stopNetwork()
        try store.save(nil)
    }

    private func stopNetwork() {
        generation += 1
        listener?.cancel()
        browser?.cancel()
        listener = nil
        browser = nil
        found = []
        busy = false
        connections.values.forEach { $0.cancel() }
    }

    private func configureNetwork() {
        guard discovery, !retired else { return }
        guard available, !paused, state != nil || pending else {
            if listener != nil || browser != nil { stopNetwork() }
            return
        }
        let params = NWParameters.tcp
        params.prohibitedInterfaceTypes = [.cellular]
        if code != nil || active?.hosting == true {
            let name = (code == nil ? "L-" : "P-") + id.uuidString
            if let listener {
                if listener.service?.name != name { listener.service = .init(name:name, type:Self.service) }
                return
            }
            do {
                let server = try NWListener(using:params)
                listener = server
                server.service = .init(name:name, type:Self.service)
                server.newConnectionHandler = { [weak self, weak server] connection in
                    Task { @MainActor in
                        guard let self, let server, self.listener === server else { connection.cancel(); return }
                        self.accept(connection)
                    }
                }
                server.stateUpdateHandler = { [weak self, weak server] event in
                    Task { @MainActor in
                        guard let self, let server, self.listener === server else { return }
                        switch event {
                        case .failed: self.networkError(); server.cancel(); self.listener = nil
                        case .waiting: self.networkError()
                        case .ready: self.notice = nil
                        default: break
                        }
                    }
                }
                server.start(queue:.main)
            } catch { networkError() }
        } else if browser == nil {
            let finder = NWBrowser(for:.bonjour(type:Self.service, domain:"local."), using:params)
            browser = finder
            finder.browseResultsChangedHandler = { [weak self, weak finder] results,_ in
                Task { @MainActor in
                    guard let self, let finder, self.browser === finder else { return }
                    self.found = results
                    self.syncNow()
                }
            }
            finder.stateUpdateHandler = { [weak self, weak finder] event in
                Task { @MainActor in
                    guard let self, let finder, self.browser === finder else { return }
                    switch event {
                    case .failed: self.networkError(); finder.cancel(); self.browser = nil; self.found = []
                    case .waiting: self.networkError()
                    default: break
                    }
                }
            }
            finder.start(queue:.main)
        }
    }

    private func networkError() {
        notice = "Check your connection and allow ChatGPT Cost Lens in System Settings → Privacy & Security → Local Network."
    }

    func syncNow() {
        guard available, !paused, discovery, !busy, joining || active?.hosting == false else { return }
        configureNetwork()
        var candidates = [UUID:NWEndpoint]()
        for result in found {
            guard case let .service(name,_,_,_) = result.endpoint,
                  let host = UUID(uuidString:String(name.dropFirst(2))), host != id,
                  joining ? name.hasPrefix("P-") : host == active?.primary else { continue }
            if candidates[host] == nil || name.hasPrefix("L-") { candidates[host] = result.endpoint }
        }
        guard !candidates.isEmpty else {
            if !joining { notice = "Waiting for the primary Mac on this network." }
            return
        }
        let ticket = generation, pass = joinCode
        busy = true
        Task {
            defer { if generation == ticket { busy = false } }
            var failure: Error = SyncFailure.offline
            for (host, endpoint) in candidates.prefix(4) {
                guard generation == ticket else { return }
                do {
                    try await exchange(endpoint, host:host, code:pass)
                    return
                } catch {
                    guard ticket == generation else { return }
                    failure = error
                }
            }
            let reason: ProductAnalytics.Reason
            switch failure {
            case SyncFailure.differentAccount: reason = .account
            case SyncFailure.storage: reason = .storage
            case SyncFailure.wrongCode, SyncFailure.invalid: reason = .invalid
            case SyncFailure.expired: reason = .expired
            default: reason = .offline
            }
            if joining { cancel(reason: reason) }
            else { ProductAnalytics.shared.track(.sync, mode: .code, entry: .background, outcome: .failed, reason: reason) }
            notice = Self.problem(failure)
        }
    }

    private static func problem(_ error: Error) -> String {
        switch error {
        case SyncFailure.differentAccount: return "Sign in to the same ChatGPT account and workspace on each Mac."
        case SyncFailure.wrongCode, SyncFailure.expired: return "Check the six digits or show a new code."
        case SyncFailure.oversized: return "Too much usage to sync. Showing the last available data."
        case SyncFailure.storage: return "Couldn’t save sync data. Check storage on this Mac."
        case SyncFailure.invalid: return "Incompatible data. Update ChatGPT Cost Lens on both Macs."
        default: return "Connection interrupted. Check the code and keep both Macs awake on the same network."
        }
    }

    private func start(_ connection: NWConnection) -> UUID {
        let token = UUID()
        connections[token] = connection
        connection.start(queue:.global(qos:.utility))
        DispatchQueue.global().asyncAfter(deadline:.now()+30) { [weak connection] in connection?.cancel() }
        return token
    }

    func accept(_ connection: NWConnection) {
        guard connections.count < 8, available, !paused, code != nil || active?.hosting == true
        else { connection.cancel(); return }
        let ticket = generation, token = start(connection)
        Task {
            defer { connection.cancel(); connections[token] = nil }
            do { try await serve(Channel(connection), ticket:ticket) }
            catch {
                guard generation == ticket else { return }
                if attempts >= 5 && code != nil && !enrolling {
                    cancel(reason: .invalid)
                    notice = "Too many attempts. Show a new code."
                } else if case SyncFailure.storage = error { notice = Self.problem(error) }
            }
        }
    }

    private func serve(_ channel: Channel, ticket: Int) async throws {
        let hello = try await channel.receive(Hello.self)
        let owner = try check(ticket)
        guard hello.host == id, hello.client != id else { throw SyncFailure.invalid }
        let key: Data
        let peer = hello.client
        var reserved = false
        defer { if reserved { enrolling = false } }
        if hello.pairing {
            guard let code, expires > Date(), !enrolling, attempts < 5
            else { throw SyncFailure.expired }
            attempts += 1
            enrolling = true
            reserved = true
            key = try await channel.pair(code:code, server:true)
        } else {
            guard let saved = active?.secrets[peer] else { throw SyncFailure.invalid }
            key = saved
        }
        try await channel.secure(key:key, server:true, client:peer, host:id)
        _ = try check(ticket)
        let known = state?.sources.first { $0.device == peer }
        let salt = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
        try await channel.send(Welcome(challenge:salt, owner:scopeProof(owner,salt,"primary"), known:known?.cacheVersion))
        let update = try await channel.receive(Update.self, limit:SyncBatch.limit + 8192)
        _ = try check(ticket)
        guard scopeProof(owner,salt,"secondary") == update.owner, update.source.device == peer, update.known.count <= 5,
              !reserved || (code != nil && expires > Date()) else { throw SyncFailure.invalid }
        let batch = try update.source.restored(from:known)
        _ = try batch.events()
        let own = try await localBatch()
        _ = try check(ticket)
        let sources = state?.sources ?? []
        let outgoing = ([own] + sources.filter { $0.device != peer }).map {
            $0.sending(ifNewTo:update.known[$0.device])
        }
        try await channel.send(Reply(plan:localPlan, zone:state?.zone ?? TimeZone.current.identifier, sources:outgoing))
        guard try await channel.receive(Bool.self) else { throw SyncFailure.offline }
        _ = try check(ticket)
        guard !reserved || (code != nil && expires > Date()) else { throw SyncFailure.expired }
        var next = state ?? SyncState(id:id, primary:id, owner:owner, secrets:[:], sources:[],
                                     plan:localPlan, zone:TimeZone.current.identifier, includeHermes:false)
        next.secrets[peer] = key
        next.sources.removeAll { $0.device == peer }
        next.sources.append(batch)
        try commit(next)
        if reserved {
            ProductAnalytics.shared.track(.connection, mode: .code, outcome: .success)
            code = nil
            expiryTask?.cancel()
            notice = "Mac connected. Sync is automatic."
            configureNetwork()
        }
        ProductAnalytics.shared.track(.paired, mode: .code)
        try await channel.send(true)
    }

    func exchange(_ endpoint: NWEndpoint, host: UUID, code: String?) async throws {
        let ticket = generation, owner = try check(generation)
        guard host != id, code != nil ? state == nil : active?.primary == host else { throw SyncFailure.invalid }
        let connection = NWConnection(to:endpoint, using:.tcp)
        let token = start(connection)
        defer { connection.cancel(); connections[token] = nil }
        let channel = Channel(connection)
        try await channel.send(Hello(client:id, host:host, pairing:code != nil))
        let key: Data
        if let code { key = try await channel.pair(code:code, server:false) }
        else if let saved = active?.secrets[host] { key = saved }
        else { throw SyncFailure.invalid }
        try await channel.secure(key:key, server:false, client:id, host:host)
        let welcome = try await channel.receive(Welcome.self)
        guard welcome.challenge.count == 32, welcome.owner == scopeProof(owner,welcome.challenge,"primary")
        else { throw SyncFailure.differentAccount }
        let old = state?.sources ?? []
        let known = Dictionary(uniqueKeysWithValues:old.map { ($0.device,$0.cacheVersion) })
        let batch = try await localBatch()
        _ = try check(ticket)
        try await channel.send(Update(owner:scopeProof(owner,welcome.challenge,"secondary"), source:batch.sending(ifNewTo:welcome.known), known:known))
        let reply = try await channel.receive(Reply.self, limit:5 * SyncBatch.limit + 16384)
        _ = try check(ticket)
        guard reply.sources.count <= 5, reply.sources.contains(where: { $0.device == host }) else {
            throw SyncFailure.invalid
        }
        let fresh = try reply.sources.map { source in
            try source.restored(from:old.first(where:{ $0.device == source.device }))
        }
        for source in fresh { _ = try source.events() }
        let next = SyncState(id:id, primary:host, owner:owner, secrets:[host:key], sources:fresh,
                             plan:reply.plan, zone:reply.zone, includeHermes:state?.includeHermes ?? false,
                             includeOpenClaw:state?.includeOpenClaw)
        try next.validate()
        // Check that the local store can be written before the primary consumes its code.
        if code != nil { try store.save(next) }
        do {
            try await channel.send(true)
            guard try await channel.receive(Bool.self) else { throw SyncFailure.offline }
            _ = try check(ticket)
            try commit(next)
            if code != nil { ProductAnalytics.shared.track(.connection, mode: .code, outcome: .success) }
            else { ProductAnalytics.shared.track(.sync, mode: .code, entry: .background, outcome: .success) }
            ProductAnalytics.shared.track(.paired, mode: .code)
        } catch {
            if code != nil && state == nil { try? store.save(nil) }
            throw error
        }
        // The one-time service is withdrawn after enrollment. Never reuse its
        // stale DNS record while Bonjour is announcing the permanent service.
        if code != nil {
            found = found.filter { $0.endpoint != endpoint }
        }
        lastExchange = Date()
        joining = false
        searchTask?.cancel()
        joinCode = nil
        notice = code == nil ? nil : "Connected. Sync is automatic."
    }
}
