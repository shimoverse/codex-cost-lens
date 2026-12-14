import CryptoKit
import Foundation
import Network
import Synchronization

// One started TCP connection. The caller owns its timeout and cancellation.
// Each frame has a big-endian UInt32 byte length, then a binary plist envelope.
// Once secure, only AES-GCM ciphertext and a 16-byte tag follow the length.
final class Channel: Sendable {
    private static let plainLimit = 4096
    private static let wireLimit = 74 * 1024 * 1024
    private static let tagLength = 16
    private let connection: NWConnection
    init(_ connection: NWConnection) { self.connection = connection }

    private struct Out<T: Encodable>: Encodable { let value: T }
    private struct In<T: Decodable>: Decodable { let value: T }

    private struct Cipher: Sendable {
        let key: SymmetricKey
        let direction: UInt32
        var sequence: UInt64 = 0

        // Independently derived directional keys and implicit ordered nonces.
        // Record zero authenticates the handshake. Applications start at one.
        func nonce() throws -> AES.GCM.Nonce {
            var bytes = withUnsafeBytes(of: direction.bigEndian) { Data($0) }
            withUnsafeBytes(of: sequence.bigEndian) { bytes.append(contentsOf: $0) }
            return try AES.GCM.Nonce(data: bytes)
        }
    }

    private struct State {
        var sending = false, receiving = false, paired = false, failed = false
        var outgoing: Cipher?, incoming: Cipher?
    }
    private let state = Mutex(State())
    private enum Operation { case send, receive, pair, secure }

    // One reader and one writer may run together. Handshakes are exclusive.
    // A failed exchange invalidates the whole channel. Never retry a nonce.
    private func perform<T>(_ op: Operation, _ body: (Cipher?) async throws -> T) async throws -> T {
        let cipher = try state.withLock { s -> Cipher? in
            guard !s.failed, op == .receive || !s.sending, op == .send || !s.receiving,
                  !s.paired || op == .secure else { throw SyncFailure.invalid }
            switch op {
            case .send:
                guard s.outgoing?.sequence != UInt64.max else { throw SyncFailure.invalid }
                s.sending = true
                return s.outgoing
            case .receive:
                guard s.incoming?.sequence != UInt64.max else { throw SyncFailure.invalid }
                s.receiving = true
                return s.incoming
            case .pair, .secure:
                guard s.outgoing == nil else { throw SyncFailure.invalid }
                s.sending = true
                s.receiving = true
                return nil
            }
        }
        do {
            let result = try await body(cipher)
            try state.withLock { s in
                guard !s.failed else { throw SyncFailure.invalid }
                if op == .send { s.outgoing?.sequence += 1 }
                if op == .receive { s.incoming?.sequence += 1 }
                if op != .receive { s.sending = false }
                if op != .send { s.receiving = false }
                s.paired = op == .pair
            }
            return result
        } catch {
            state.withLock { $0.failed = true }
            throw (error as? SyncFailure) ?? SyncFailure.invalid
        }
    }

    func send<T: Encodable>(_ value: T) async throws {
        try await perform(.send) { try await self.write(value, cipher: $0) }
    }

    func receive<T: Decodable>(_ type: T.Type, limit: Int = 4096) async throws -> T {
        try await perform(.receive) { try await self.read(type, limit: limit, cipher: $0) }
    }

    // The connecting client sends its SPAKE2 public point and proof first.
    // Failed confirmation never reveals the server proof or returns a key.
    func pair(code: String, server: Bool) async throws -> Data {
        try await perform(.pair) { _ in
            let exchange: Pairing
            do { exchange = try Pairing(code: code, server: server) }
            catch { throw SyncFailure.wrongCode }
            if !server { try await self.write(exchange.message) }
            let peer = try await self.read(Data.self, limit: 256)
            let result = try exchange.finish(peer: peer)
            try await self.write(server ? exchange.message : result.proof)
            let proof = try await self.read(Data.self, limit: 256)
            guard result.verify(proof) else {
                if server { try? await self.write(Data()) }
                throw SyncFailure.wrongCode
            }
            if server { try await self.write(result.proof) }
            return result.key
        }
    }

    // Bind both device IDs and two fresh 256-bit challenges to this exchange.
    // Confirm the derived keys in both directions before sharing any usage.
    func secure(key: Data, server: Bool, client: UUID, host: UUID) async throws {
        try await perform(.secure) { _ in
            guard key.count == 16, client != host else { throw SyncFailure.invalid }
            let local = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            if !server { try await self.write(local) }
            let peer = try await self.read(Data.self, limit: 256)
            guard peer.count == 32, peer != local else { throw SyncFailure.invalid }
            if server { try await self.write(local) }
            let salt = server ? peer + local : local + peer
            var context = Data("Cost Lens LAN v1".utf8)
            withUnsafeBytes(of: client.uuid) { context.append(contentsOf: $0) }
            withUnsafeBytes(of: host.uuid) { context.append(contentsOf: $0) }
            func traffic(_ direction: UInt8) -> Cipher {
                let derived = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key),
                    salt: salt, info: context + Data([direction]), outputByteCount: 32)
                return Cipher(key: derived, direction: UInt32(direction))
            }
            var outgoing = traffic(server ? 2 : 1), incoming = traffic(server ? 1 : 2)
            if !server { try await self.write(true, cipher: outgoing) }
            guard try await self.read(Bool.self, limit: 256, cipher: incoming) else {
                throw SyncFailure.invalid
            }
            if server { try await self.write(true, cipher: outgoing) }
            outgoing.sequence = 1
            incoming.sequence = 1
            self.state.withLock {
                $0.outgoing = outgoing
                $0.incoming = incoming
            }
        }
    }

    private func write<T: Encodable>(_ value: T, cipher: Cipher? = nil) async throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let body = try encoder.encode(Out(value: value))
        let count = body.count + (cipher == nil ? 0 : Self.tagLength)
        guard count <= (cipher == nil ? Self.plainLimit : Self.wireLimit) else {
            throw SyncFailure.oversized
        }
        var packet = withUnsafeBytes(of: UInt32(count).bigEndian) { Data($0) }
        if let cipher {
            let box = try AES.GCM.seal(body, using: cipher.key, nonce: cipher.nonce(), authenticating: packet)
            packet.append(box.ciphertext)
            packet.append(box.tag)
        } else { packet.append(body) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: packet, completion: .contentProcessed { error in
                if error != nil { continuation.resume(throwing: SyncFailure.offline) }
                else { continuation.resume() }
            })
        }
    }

    private func read<T: Decodable>(_ type: T.Type, limit: Int, cipher: Cipher? = nil) async throws -> T {
        let header = try await readExactly(4)
        let count = header.reduce(0) { ($0 << 8) | Int($1) }
        let tag = cipher == nil ? 0 : Self.tagLength
        guard count > tag else { throw SyncFailure.invalid }
        guard count <= (cipher == nil ? Self.plainLimit : Self.wireLimit), count - tag <= limit
        else { throw SyncFailure.oversized }
        let data = try await readExactly(count)
        let body: Data
        if let cipher {
            let box = try AES.GCM.SealedBox(nonce: cipher.nonce(), ciphertext: data.dropLast(tag),
                                            tag: data.suffix(tag))
            body = try AES.GCM.open(box, using: cipher.key, authenticating: header)
        } else { body = data }
        guard body.starts(with: "bplist00".utf8) else { throw SyncFailure.invalid }
        return try PropertyListDecoder().decode(In<T>.self, from: body).value
    }

    // Never reserve the announced size. Grow only as actual bounded chunks arrive.
    private func readExactly(_ count: Int) async throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            let size = min(64 * 1024, count - bytes.count)
            let part: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: size, maximumLength: size) { data, _, _, error in
                    guard error == nil, let data, !data.isEmpty, data.count <= size else {
                        continuation.resume(throwing: SyncFailure.offline)
                        return
                    }
                    continuation.resume(returning: data)
                }
            }
            bytes.append(part)
        }
        return bytes
    }
}
