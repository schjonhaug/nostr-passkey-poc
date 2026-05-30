import CryptoKit
import Foundation

struct NostrEvent: Codable, Identifiable, Hashable {
    let id: String
    let pubkey: String
    let createdAt: Int
    let kind: Int
    let tags: [[String]]
    let content: String
    let sig: String

    enum CodingKeys: String, CodingKey {
        case id
        case pubkey
        case createdAt = "created_at"
        case kind
        case tags
        case content
        case sig
    }

    static func event(kind: Int, content: String, tags: [[String]] = [], signedBy privateKey: Data, publicKeyHex: String) throws -> NostrEvent {
        let createdAt = Int(Date().timeIntervalSince1970)
        let eventID = eventID(pubkey: publicKeyHex, createdAt: createdAt, kind: kind, tags: tags, content: content)
        let signature = try NostrCrypto.schnorrSignature(messageHash: Data(hexString: eventID)!, privateKey: privateKey)
        return NostrEvent(
            id: eventID,
            pubkey: publicKeyHex,
            createdAt: createdAt,
            kind: kind,
            tags: tags,
            content: content,
            sig: signature.hexString
        )
    }

    static func textNote(content: String, signedBy privateKey: Data, publicKeyHex: String) throws -> NostrEvent {
        try event(kind: 1, content: content, signedBy: privateKey, publicKeyHex: publicKeyHex)
    }

    static func profileMetadata(displayName: String, signedBy privateKey: Data, publicKeyHex: String) throws -> NostrEvent {
        let metadata = NostrProfileMetadata(name: displayName, displayName: displayName)
        let content = String(decoding: try JSONEncoder.nostr.encode(metadata), as: UTF8.self)
        return try event(kind: 0, content: content, signedBy: privateKey, publicKeyHex: publicKeyHex)
    }

    private static func eventID(pubkey: String, createdAt: Int, kind: Int, tags: [[String]], content: String) -> String {
        let payload = NostrEventPayload(pubkey: pubkey, createdAt: createdAt, kind: kind, tags: tags, content: content)
        let encoded = try! JSONEncoder.nostr.encode(payload)
        return Data(SHA256.hash(data: encoded)).hexString
    }
}

struct NostrProfileMetadata: Codable {
    let name: String?
    let displayName: String?

    enum CodingKeys: String, CodingKey {
        case name
        case displayName = "display_name"
    }
}

private struct NostrEventPayload: Encodable {
    let marker = 0
    let pubkey: String
    let createdAt: Int
    let kind: Int
    let tags: [[String]]
    let content: String

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(marker)
        try container.encode(pubkey)
        try container.encode(createdAt)
        try container.encode(kind)
        try container.encode(tags)
        try container.encode(content)
    }
}

extension JSONEncoder {
    static var nostr: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }
}

enum RelayMessage {
    static func event(_ event: NostrEvent) throws -> String {
        let eventData = try JSONEncoder.nostr.encode(event)
        let eventObject = try JSONSerialization.jsonObject(with: eventData)
        let data = try JSONSerialization.data(withJSONObject: ["EVENT", eventObject])
        return String(decoding: data, as: UTF8.self)
    }

    static func request(subscriptionID: String, author: String, kinds: [Int], limit: Int = 100) throws -> String {
        let filter = NostrFilter(authors: [author], kinds: kinds, limit: limit)
        let filterData = try JSONEncoder.nostr.encode(filter)
        let filterObject = try JSONSerialization.jsonObject(with: filterData)
        let data = try JSONSerialization.data(withJSONObject: ["REQ", subscriptionID, filterObject])
        return String(decoding: data, as: UTF8.self)
    }

    static func close(subscriptionID: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: ["CLOSE", subscriptionID])
        return String(decoding: data, as: UTF8.self)
    }
}

private struct NostrFilter: Encodable {
    let authors: [String]
    let kinds: [Int]
    let limit: Int
}

struct AnyEncodable: Encodable {
    private let encodeValue: (Encoder) throws -> Void

    init<T: Encodable>(_ wrapped: T) {
        encodeValue = wrapped.encode
    }

    func encode(to encoder: Encoder) throws {
        try encodeValue(encoder)
    }
}
