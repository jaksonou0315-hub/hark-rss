import Foundation
import Security

/// 115 proapi 加解密（RSA + XOR），算法与 115driver / fake115 一致。用于 proapi.115.com/app/chrome/downurl，
/// 这个接口没有 webapi 下载接口的大文件限制。
enum M115 {
    private static let nHex = "8686980c0f5a24c4b9d43020cd2c22703ff3f450756529058b1cf88f09b86021" +
        "36477198a6e2683149659bd122c33592fdb5ad47944ad1ea4d36c6b172aad633" +
        "8c3bb6ac6227502d010993ac967d1aef00f0c8e038de2e4d3bc2ec368af2e9f1" +
        "0a6f1eda4f7262f136420c07c331b871bf139f74f3010e3c4fe57df3afb71683"
    private static let keyLen = 128
    private static let seed: [UInt8] = [
        0xf0, 0xe5, 0x69, 0xae, 0xbf, 0xdc, 0xbf, 0x8a, 0x1a, 0x45, 0xe8, 0xbe, 0x7d, 0xa6, 0x73, 0xb8,
        0xde, 0x8f, 0xe7, 0xc4, 0x45, 0xda, 0x86, 0xc4, 0x9b, 0x64, 0x8b, 0x14, 0x6a, 0xb4, 0xf1, 0xaa,
        0x38, 0x01, 0x35, 0x9e, 0x26, 0x69, 0x2c, 0x86, 0x00, 0x6b, 0x4f, 0xa5, 0x36, 0x34, 0x62, 0xa6,
        0x2a, 0x96, 0x68, 0x18, 0xf2, 0x4a, 0xfd, 0xbd, 0x6b, 0x97, 0x8f, 0x4d, 0x8f, 0x89, 0x13, 0xb7,
        0x6c, 0x8e, 0x93, 0xed, 0x0e, 0x0d, 0x48, 0x3e, 0xd7, 0x2f, 0x88, 0xd8, 0xfe, 0xfe, 0x7e, 0x86,
        0x50, 0x95, 0x4f, 0xd1, 0xeb, 0x83, 0x26, 0x34, 0xdb, 0x66, 0x7b, 0x9c, 0x7e, 0x9d, 0x7a, 0x81,
        0x32, 0xea, 0xb6, 0x33, 0xde, 0x3a, 0xa9, 0x59, 0x34, 0x66, 0x3b, 0xaa, 0xba, 0x81, 0x60, 0x48,
        0xb9, 0xd5, 0x81, 0x9c, 0xf8, 0x6c, 0x84, 0x77, 0xff, 0x54, 0x78, 0x26, 0x5f, 0xbe, 0xe8, 0x1e,
        0x36, 0x9f, 0x34, 0x80, 0x5c, 0x45, 0x2c, 0x9b, 0x76, 0xd5, 0x1b, 0x8f, 0xcc, 0xc3, 0xb8, 0xf5,
    ]
    private static let clientKey: [UInt8] = [0x78, 0x06, 0xad, 0x4c, 0x33, 0x86, 0x5d, 0x18, 0x4c, 0x01, 0x3f, 0x46]

    private static let publicKey: SecKey? = {
        var n = [UInt8](); var i = nHex.startIndex
        while i < nHex.endIndex { let j = nHex.index(i, offsetBy: 2); n.append(UInt8(nHex[i..<j], radix: 16)!); i = j }
        let der: [UInt8] = [0x30, 0x81, 0x89, 0x02, 0x81, 0x81, 0x00] + n + [0x02, 0x03, 0x01, 0x00, 0x01]
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
                                    kSecAttrKeySizeInBits as String: 1024]
        return SecKeyCreateWithData(Data(der) as CFData, attrs as CFDictionary, nil)
    }()

    /// m^e mod n on one 128-byte block
    private static func modExp(_ block: [UInt8]) -> [UInt8]? {
        guard let k = publicKey,
              let out = SecKeyCreateEncryptedData(k, .rsaEncryptionRaw, Data(block) as CFData, nil) as Data? else { return nil }
        let b = [UInt8](out)
        return b.count < keyLen ? [UInt8](repeating: 0, count: keyLen - b.count) + b : b
    }

    private static func deriveKey(_ s: [UInt8], _ size: Int) -> [UInt8] {
        (0..<size).map { i in (s[i] &+ seed[size * i]) ^ seed[size * (size - i - 1)] }
    }
    private static func xor(_ d: inout [UInt8], _ key: [UInt8]) {
        let mod = d.count % 4
        for i in 0..<mod { d[i] ^= key[i % key.count] }
        if mod < d.count { for i in mod..<d.count { d[i] ^= key[(i - mod) % key.count] } }
    }

    static func newKey() -> [UInt8] { (0..<16).map { _ in UInt8.random(in: 0...255) } }

    static func encode(_ input: [UInt8], key: [UInt8]) -> String? {
        var body = input
        xor(&body, deriveKey(key, 4)); body.reverse(); xor(&body, clientKey)
        var buf = key + body, out = [UInt8]()
        while !buf.isEmpty {
            let slice = Array(buf.prefix(keyLen - 11)); buf.removeFirst(slice.count)
            let pad = keyLen - slice.count - 3
            var blk = [UInt8](repeating: 0, count: keyLen)
            blk[1] = 2
            for i in 0..<pad { blk[2 + i] = UInt8.random(in: 0...254) % 0xff + 1 }
            blk[pad + 2] = 0
            blk.replaceSubrange((pad + 3)..<keyLen, with: slice)
            guard let c = modExp(blk) else { return nil }
            out += c
        }
        return Data(out).base64EncodedString()
    }

    static func decode(_ s: String, key: [UInt8]) -> [UInt8]? {
        guard let d = Data(base64Encoded: s) else { return nil }
        var all = [UInt8](d), plain = [UInt8]()
        while !all.isEmpty {
            let slice = Array(all.prefix(keyLen)); all.removeFirst(slice.count)
            guard let r = modExp(slice) else { return nil }
            var t = r
            while t.first == 0 { t.removeFirst() }          // big.Int.Bytes() drops leading zeros
            if let z = t.dropFirst().firstIndex(of: 0) { plain += t[(z + 1)...] }
        }
        guard plain.count > 16 else { return nil }
        var out = Array(plain[16...])
        xor(&out, deriveKey(Array(plain[0..<16]), 12)); out.reverse(); xor(&out, deriveKey(key, 4))
        return out
    }
}
