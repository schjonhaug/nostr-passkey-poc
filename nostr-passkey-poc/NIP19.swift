import Foundation

enum NIP19 {
    static func npub(publicKeyHex: String) -> String? {
        guard let publicKeyData = Data(hexString: publicKeyHex),
              publicKeyData.count == 32 else {
            return nil
        }

        return Bech32.encode(hrp: "npub", data: convertBits([UInt8](publicKeyData), from: 8, to: 5, pad: true))
    }

    static func nevent(eventID: String, relays: [URL], author: String, kind: Int) -> String? {
        guard let eventIDData = Data(hexString: eventID),
              let authorData = Data(hexString: author),
              eventIDData.count == 32,
              authorData.count == 32 else {
            return nil
        }

        var payload = [UInt8]()
        appendTLV(type: 0, value: [UInt8](eventIDData), to: &payload)
        for relay in relays {
            appendTLV(type: 1, value: [UInt8](relay.absoluteString.utf8), to: &payload)
        }
        appendTLV(type: 2, value: [UInt8](authorData), to: &payload)
        appendTLV(type: 3, value: [
            UInt8((kind >> 24) & 0xff),
            UInt8((kind >> 16) & 0xff),
            UInt8((kind >> 8) & 0xff),
            UInt8(kind & 0xff)
        ], to: &payload)

        return Bech32.encode(hrp: "nevent", data: convertBits(payload, from: 8, to: 5, pad: true))
    }

    private static func appendTLV(type: UInt8, value: [UInt8], to payload: inout [UInt8]) {
        guard value.count <= 255 else { return }
        payload.append(type)
        payload.append(UInt8(value.count))
        payload.append(contentsOf: value)
    }

    private static func convertBits(_ data: [UInt8], from: Int, to: Int, pad: Bool) -> [UInt8] {
        var accumulator = 0
        var bits = 0
        let maxValue = (1 << to) - 1
        var result = [UInt8]()

        for value in data {
            accumulator = (accumulator << from) | Int(value)
            bits += from
            while bits >= to {
                bits -= to
                result.append(UInt8((accumulator >> bits) & maxValue))
            }
        }

        if pad, bits > 0 {
            result.append(UInt8((accumulator << (to - bits)) & maxValue))
        }

        return result
    }
}

private enum Bech32 {
    private static let charset = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")

    static func encode(hrp: String, data: [UInt8]) -> String {
        let checksum = createChecksum(hrp: hrp, data: data)
        let encoded = (data + checksum).map { charset[Int($0)] }
        return "\(hrp)1\(String(encoded))"
    }

    private static func createChecksum(hrp: String, data: [UInt8]) -> [UInt8] {
        let values = hrpExpand(hrp) + data + [UInt8](repeating: 0, count: 6)
        let polymod = polymod(values) ^ 1
        return (0..<6).map { index in
            UInt8((polymod >> (5 * (5 - index))) & 31)
        }
    }

    private static func hrpExpand(_ hrp: String) -> [UInt8] {
        let scalars = hrp.unicodeScalars.map { UInt8($0.value) }
        return scalars.map { $0 >> 5 } + [0] + scalars.map { $0 & 31 }
    }

    private static func polymod(_ values: [UInt8]) -> Int {
        let generator = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        var checksum = 1

        for value in values {
            let top = checksum >> 25
            checksum = ((checksum & 0x1ffffff) << 5) ^ Int(value)
            for index in 0..<5 where ((top >> index) & 1) == 1 {
                checksum ^= generator[index]
            }
        }

        return checksum
    }
}
