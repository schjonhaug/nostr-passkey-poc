import CryptoKit
import Foundation
import P256K

enum NostrCrypto {
    static func xOnlyPublicKey(for privateKey: Data) throws -> Data {
        let key = try P256K.Schnorr.PrivateKey(dataRepresentation: [UInt8](privateKey))
        return Data(key.xonly.bytes)
    }

    static func compressedPublicKey(for privateKey: Data) throws -> Data {
        let key = try P256K.Signing.PrivateKey(dataRepresentation: [UInt8](privateKey))
        return Data(key.publicKey.dataRepresentation)
    }

    static func schnorrSignature(messageHash: Data, privateKey: Data) throws -> Data {
        let key = try P256K.Schnorr.PrivateKey(dataRepresentation: [UInt8](privateKey))
        var message = [UInt8](messageHash)
        var aux = [UInt8](Data(SHA256.hash(data: privateKey + messageHash)))
        let signature = try key.signature(message: &message, auxiliaryRand: &aux)
        return Data(signature.dataRepresentation)
    }
}

