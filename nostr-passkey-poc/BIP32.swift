import CryptoKit
import Foundation

enum BIP32Error: Error {
    case invalidKey
    case invalidDerivation
}

struct ExtendedPrivateKey {
    let privateKey: Data
    let chainCode: Data

    static func master(seed: Data) throws -> ExtendedPrivateKey {
        let digest = HMAC<SHA512>.authenticationCode(
            for: seed,
            using: SymmetricKey(data: Data("Bitcoin seed".utf8))
        )
        let bytes = Data(digest)
        let key = bytes.prefix(32)
        guard Secp256k1Scalar.isValidPrivateKey(Data(key)) else { throw BIP32Error.invalidKey }
        return ExtendedPrivateKey(privateKey: Data(key), chainCode: Data(bytes.suffix(32)))
    }

    func derived(path: String) throws -> ExtendedPrivateKey {
        var key = self
        let components = path.split(separator: "/")
        guard components.first == "m" else { throw BIP32Error.invalidDerivation }
        for component in components.dropFirst() {
            let hardened = component.hasSuffix("'")
            let numberText = hardened ? component.dropLast() : Substring(component)
            guard let index = UInt32(numberText) else { throw BIP32Error.invalidDerivation }
            key = try key.derive(index: hardened ? index + 0x80000000 : index)
        }
        return key
    }

    private func derive(index: UInt32) throws -> ExtendedPrivateKey {
        var data = Data()
        if index >= 0x80000000 {
            data.append(0)
            data.append(privateKey)
        } else {
            data.append(try NostrCrypto.compressedPublicKey(for: privateKey))
        }
        data.append(UInt8((index >> 24) & 0xff))
        data.append(UInt8((index >> 16) & 0xff))
        data.append(UInt8((index >> 8) & 0xff))
        data.append(UInt8(index & 0xff))

        let digest = HMAC<SHA512>.authenticationCode(for: data, using: SymmetricKey(data: chainCode))
        let bytes = Data(digest)
        let tweak = Data(bytes.prefix(32))
        guard Secp256k1Scalar.isValidPrivateKey(tweak),
              let childKey = Secp256k1Scalar.add(tweak, privateKey),
              Secp256k1Scalar.isValidPrivateKey(childKey) else {
            throw BIP32Error.invalidKey
        }
        return ExtendedPrivateKey(privateKey: childKey, chainCode: Data(bytes.suffix(32)))
    }
}

enum Secp256k1Scalar {
    private static let order = Data(hexString: "fffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141")!

    static func isValidPrivateKey(_ data: Data) -> Bool {
        guard data.count == 32 else { return false }
        return compare(data, Data(repeating: 0, count: 32)) > 0 && compare(data, order) < 0
    }

    static func add(_ lhs: Data, _ rhs: Data) -> Data? {
        let sum = addRaw(lhs, rhs)
        let reduced = compare(sum, order) >= 0 ? subtractRaw(sum, order) : sum
        return compare(reduced, Data(repeating: 0, count: 32)) == 0 ? nil : reduced
    }

    private static func compare(_ lhs: Data, _ rhs: Data) -> Int {
        for (a, b) in zip(lhs, rhs) {
            if a < b { return -1 }
            if a > b { return 1 }
        }
        return 0
    }

    private static func addRaw(_ lhs: Data, _ rhs: Data) -> Data {
        let a = [UInt8](lhs)
        let b = [UInt8](rhs)
        var out = [UInt8](repeating: 0, count: 32)
        var carry: UInt16 = 0
        for i in stride(from: 31, through: 0, by: -1) {
            let value = UInt16(a[i]) + UInt16(b[i]) + carry
            out[i] = UInt8(value & 0xff)
            carry = value >> 8
        }
        if carry > 0 {
            out = [UInt8](subtractRaw(Data(out), order))
        }
        return Data(out)
    }

    private static func subtractRaw(_ lhs: Data, _ rhs: Data) -> Data {
        let a = [UInt8](lhs)
        let b = [UInt8](rhs)
        var out = [UInt8](repeating: 0, count: 32)
        var borrow = 0
        for i in stride(from: 31, through: 0, by: -1) {
            var value = Int(a[i]) - Int(b[i]) - borrow
            if value < 0 {
                value += 256
                borrow = 1
            } else {
                borrow = 0
            }
            out[i] = UInt8(value)
        }
        return Data(out)
    }
}

