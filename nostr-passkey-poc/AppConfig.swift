import Foundation

enum AppConfig {
    static let relyingPartyID: String = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "PasskeyRelyingPartyID") as? String,
              !value.isEmpty
        else {
            assertionFailure("Missing PasskeyRelyingPartyID in Info.plist")
            return "example.com"
        }

        return value
    }()
    static let magicAccountMasterSalt = Data([
        0x4e, 0x59, 0x4f, 0x41, 0x53, 0x54, 0x52,
        0x54, 0x53, 0x41, 0x4f, 0x59, 0x4e
    ])
    static let defaultRelays = [
        URL(string: "wss://relay.damus.io")!,
        URL(string: "wss://nos.lol")!,
        URL(string: "wss://relay.primal.net")!
    ]
}
