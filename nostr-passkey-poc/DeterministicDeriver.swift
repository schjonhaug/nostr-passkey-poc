import Bip39
import CryptoKit
import Foundation

struct DerivedAccount {
    let accountMaster: Data
    let registryPrivateKey: Data
    let registryPublicKey: Data
    let registryPublicKeyHex: String
    let registryPublicKeyNpub: String
}

struct SaltProof: Identifiable, Equatable {
    let id = UUID()
    let salt: String
    let rootKey: Data
    let mnemonic: String
    let fingerprint: String
}

enum DeterministicDeriver {
    static func identity(accountMaster: Data) throws -> DerivedAccount {
        try account(accountMaster: accountMaster, path: "m/44'/1237'/0'/0/0")
    }

    static func saltRegistryAccount(accountMaster: Data) throws -> DerivedAccount {
        try account(accountMaster: accountMaster, path: "m/44'/1237'/55'/0/0")
    }

    private static func account(accountMaster: Data, path: String) throws -> DerivedAccount {
        let mnemonic = try Mnemonic(entropy: [UInt8](accountMaster))
        let seed = Data(mnemonic.seed())
        let privateKey = try ExtendedPrivateKey.master(seed: seed)
            .derived(path: path)
            .privateKey
        let publicKey = try NostrCrypto.xOnlyPublicKey(for: privateKey)
        return DerivedAccount(
            accountMaster: accountMaster,
            registryPrivateKey: privateKey,
            registryPublicKey: publicKey,
            registryPublicKeyHex: publicKey.hexString,
            registryPublicKeyNpub: NIP19.npub(publicKeyHex: publicKey.hexString) ?? publicKey.hexString
        )
    }

    static func saltProof(salt: String, rootKey: Data) throws -> SaltProof {
        let mnemonic = try Mnemonic(entropy: [UInt8](rootKey)).mnemonic().joined(separator: " ")
        let fingerprint = Data(SHA256.hash(data: rootKey)).shortFingerprint
        return SaltProof(salt: salt, rootKey: rootKey, mnemonic: mnemonic, fingerprint: fingerprint)
    }

    static func backupMnemonic(identityEntropy: Data) throws -> String {
        try Mnemonic(entropy: [UInt8](identityEntropy)).mnemonic().joined(separator: " ")
    }
}
