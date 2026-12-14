import Foundation
import CryptoKit

private func testPairingVector() throws {
    // Public SPAKE2-P256-SHA256-HKDF-HMAC vector from RFC 9382, Appendix B.
    // The vector calls A "server". A still uses M, and B still uses N.
    func hex(_ value: String) -> Data {
        Data(value.split(separator: " ").flatMap { group in
            stride(from: 0, to: group.count, by: 2).map {
                UInt8(group.dropFirst($0).prefix(2), radix: 16)!
            }
        })
    }
    let w = hex("2ee57912 099d3156 0b3a44b1 184b9b48 66e904c4 9d12ac50 " +
                 "42c97dca 461b1a5f")
    let x = hex("43dd0fd7 215bdcb4 82879fca 3220c6a9 68e66d70 b1356cac " +
                 "18bb26c8 4a78d729")
    let y = hex("dcb60106 f276b026 06d8ef0a 328c02e4 b629f84f 89786af5 " +
                 "befb0bc7 5b6e66be")
    let pA = hex("04a56fa8 07caaa53 a4d28dbb 9853b981 5c61a411 118a6fe5 " +
                  "16a87984 34751470 f9010153 ac33d0d5 f2047ffd b1a3e42c " +
                  "9b4e6be6 62766e1e eb411698 8ede5f91 2c")
    let pB = hex("0406557e 482bd030 97ad0cba a5df8211 5460d951 e3451962 " +
                  "f1eaf436 7a420676 d09857cc bc522686 c83d1852 abfa8ed6 " +
                  "e4a1155c f8f1543c eca528af b591a1e0 b7")
    let shared = hex("0412af7e 89717850 671913e6 b469ace6 7bd90a4d f8ce45c2 " +
                      "af190101 75e37eed 69f75897 996d5393 56e2fa6a 406d5285 " +
                      "01f907e0 4d97515f be83db27 7b715d33 25")
    let key = hex("0e0672dc 86f8e455 65d338b0 540abe69")
    let proofA = hex("58ad4aa8 8e0b60d5 061eb6b5 dd93e80d 9c4f00d1 27c65b3b " +
                      "35b1b528 1fee38f0")
    let proofB = hex("d3e2e547 f1ae04f2 dbdbf0fc 4b79f8ec ff2dff31 4b5d32fe " +
                      "9fcef2fb 26dc459b")
    let scalarsA = SymmetricKey(data: x + w), scalarsB = SymmetricKey(data: y + w)
    let a = try Pairing.point(scalars: scalarsA, server: false, peer: nil)
    let b = try Pairing.point(scalars: scalarsB, server: true, peer: nil)
    assert(a == pA && b == pB)
    let kA = try Pairing.point(scalars: scalarsA, server: false, peer: b)
    let kB = try Pairing.point(scalars: scalarsB, server: true, peer: a)
    assert(kA == shared && kB == shared)
    let client = PairResult(server: false, a: "server", b: "client",
                            pA: a, pB: b, shared: kA, scalars: scalarsA)
    let server = PairResult(server: true, a: "server", b: "client",
                            pA: a, pB: b, shared: kB, scalars: scalarsB)
    assert(client.key == key && server.key == key)
    assert(client.proof == proofA && server.proof == proofB)
    assert(client.verify(proofB) && server.verify(proofA))
}

func testPairing() throws {
    try testPairingVector()
    for invalid in ["", "12345", "1234567", "1a3456", "123 56", "１２３４５６", "١٢٣٤٥٦"] {
        assert((try? Pairing(code: invalid, server: false)) == nil)
    }
    let client = try Pairing(code: "001234", server: false)
    let copy = client
    let server = try Pairing(code: "001234", server: true)
    let second = try Pairing(code: "001234", server: false)
    assert(client.message.count == 65 && client.message != second.message)
    let a = try client.finish(peer: server.message)
    let b = try server.finish(peer: client.message)
    assert(a.key.count == 16 && a.key == b.key)
    assert(a.proof.count == 32 && a.verify(b.proof) && b.verify(a.proof))
    assert(!a.verify(a.proof) && !b.verify(b.proof))
    assert(!a.verify(b.proof.dropLast()) && !a.verify(b.proof + Data([0])))
    var changed = b.proof
    changed[0] ^= 1
    assert(!a.verify(changed))
    assert((try? copy.finish(peer: server.message)) == nil)

    let wrong = try Pairing(code: "001235", server: true)
    let c = try second.finish(peer: wrong.message)
    let d = try wrong.finish(peer: second.message)
    assert(c.key != d.key && !c.verify(d.proof) && !d.verify(c.proof))
    assert(!a.verify(d.proof))

    let badPrefix = Data([6]) + server.message.dropFirst()
    let offCurve = Data([4]) + Data(repeating: 0, count: 64)
    for invalid in [Data(), server.message.dropLast(), server.message + Data([0]), badPrefix, offCurve] {
        let attempt = try Pairing(code: "000000", server: false)
        assert((try? attempt.finish(peer: invalid)) == nil)
        assert((try? attempt.finish(peer: server.message)) == nil)
    }
    let reflection = try Pairing(code: "999999", server: true)
    assert((try? reflection.finish(peer: reflection.message)) == nil)
    print("PASS • RFC 9382 vector, both confirmations, wrong codes, invalid points and single-use pairing")
}
