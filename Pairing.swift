import CryptoKit
import Foundation
import Synchronization

// RFC 9382, SPAKE2-P256-SHA256-HKDF-HMAC. A is the connecting client.
// A new ephemeral scalar is required on every attempt, including retries.
struct Pairing: Sendable {
    private final class OneShot: Sendable {
        let scalars: Mutex<SymmetricKey?>
        init(_ key: SymmetricKey) { scalars = Mutex(key) }
        func take() throws -> SymmetricKey {
            try scalars.withLock { stored in
                guard let key = stored else { throw CryptoKitError.authenticationFailure }
                stored = nil
                return key
            }
        }
    }

    let message: Data
    private let server: Bool
    private let ephemeral: OneShot

    init(code: String, server: Bool) throws {
        guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw CryptoKitError.incorrectParameterSize
        }
        var material = Data(count: 64)
        defer { material.resetBytes(in: 0..<64) }
        let ok = material.withUnsafeMutableBytes {
            lens_pair_secret(Array(code.utf8), $0.bindMemory(to: UInt8.self).baseAddress)
        }
        guard ok == 1 else { throw CryptoKitError.authenticationFailure }
        let scalars = SymmetricKey(data: material)
        self.server = server
        ephemeral = OneShot(scalars)
        message = try Self.point(scalars: scalars, server: server, peer: nil)
    }

    static func point(scalars: SymmetricKey, server: Bool, peer: Data?) throws -> Data {
        guard scalars.bitCount == 512, peer == nil || peer?.count == 65 else {
            throw CryptoKitError.incorrectParameterSize
        }
        var result = Data(count: 65)
        let ok = result.withUnsafeMutableBytes { output in
            scalars.withUnsafeBytes { input in
                func calculate(_ point: UnsafePointer<UInt8>?) -> Int32 {
                    lens_pair_point(input.bindMemory(to: UInt8.self).baseAddress,
                                    server ? 1 : 0, point, output.bindMemory(to: UInt8.self).baseAddress)
                }
                guard let peer else { return calculate(nil) }
                return peer.withUnsafeBytes { calculate($0.bindMemory(to: UInt8.self).baseAddress) }
            }
        }
        guard ok == 1 else { throw CryptoKitError.authenticationFailure }
        return result
    }

    func finish(peer: Data) throws -> PairResult {
        let scalars = try ephemeral.take()
        guard peer != message else { throw CryptoKitError.authenticationFailure }
        var shared = try Self.point(scalars: scalars, server: server, peer: peer)
        defer { shared.resetBytes(in: 0..<65) }
        return PairResult(server: server, a: "Cost Lens client v1", b: "Cost Lens server v1",
                          pA: server ? peer : message, pB: server ? message : peer,
                          shared: shared, scalars: scalars)
    }
}

struct PairResult: Sendable {
    // The caller must verify the other party's proof before using the key.
    let key: Data
    let proof: Data
    private let expected: HMAC<SHA256>.MAC

    func verify(_ proof: Data) -> Bool {
        // CryptoKit's MAC equality uses constant-time comparison.
        proof.count == expected.byteCount && expected == proof
    }

    // RFC 9382 sections 3.3 and 4. Only the derived key and confirmations survive.
    init(server: Bool, a: String, b: String, pA: Data, pB: Data, shared: Data, scalars: SymmetricKey) {
        var transcript = Data()
        transcript.reserveCapacity(384)
        defer { transcript.resetBytes(in: 0..<transcript.count) }
        func append(_ data: Data) {
            var length = UInt64(data.count).littleEndian
            withUnsafeBytes(of: &length) { transcript.append(contentsOf: $0) }
            transcript.append(data)
        }
        append(Data(a.utf8))
        append(Data(b.utf8))
        append(pA)
        append(pB)
        append(shared)
        var w = scalars.withUnsafeBytes { Data($0.suffix(32)) }
        append(w)
        w.resetBytes(in: 0..<32)

        let digest = SHA256.hash(data: transcript)
        key = Data(digest.prefix(16))
        let confirmation = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(digest.suffix(16))),
            info: Data("ConfirmationKeys".utf8), outputByteCount: 32
        )
        let (client, host) = confirmation.withUnsafeBytes { bytes in
            (SymmetricKey(data: bytes.prefix(16)), SymmetricKey(data: bytes.suffix(16)))
        }
        proof = Data(HMAC<SHA256>.authenticationCode(for: transcript, using: server ? host : client))
        expected = HMAC<SHA256>.authenticationCode(for: transcript, using: server ? client : host)
    }
}
