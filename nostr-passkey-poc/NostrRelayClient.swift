import Foundation

@MainActor
final class NostrRelayClient: NSObject, URLSessionWebSocketDelegate {
    enum RelayClientError: LocalizedError {
        case noRelayAccepted
        case relayRejected(String)

        var errorDescription: String? {
            switch self {
            case .noRelayAccepted:
            "No relay accepted or returned the requested data."
            case let .relayRejected(message):
                "Relay rejected the event: \(message)"
            }
        }
    }

    private let relays: [URL]

    init(relays: [URL]) {
        self.relays = relays
    }

    func publishSalt(_ salt: String, account: DerivedAccount) async throws -> PublishedNostrEvent {
        let event = try NostrEvent.textNote(
            content: salt,
            signedBy: account.registryPrivateKey,
            publicKeyHex: account.registryPublicKeyHex
        )
        return try await publish(event)
    }

    func publishProfile(displayName: String, identity: DerivedAccount) async throws -> PublishedNostrEvent {
        let event = try NostrEvent.profileMetadata(
            displayName: displayName,
            signedBy: identity.registryPrivateKey,
            publicKeyHex: identity.registryPublicKeyHex
        )
        return try await publish(event)
    }

    func publishNote(_ content: String, identity: DerivedAccount) async throws -> PublishedNostrEvent {
        let event = try NostrEvent.textNote(
            content: content,
            signedBy: identity.registryPrivateKey,
            publicKeyHex: identity.registryPublicKeyHex
        )
        return try await publish(event)
    }

    func publish(_ event: NostrEvent) async throws -> PublishedNostrEvent {
        var acceptedRelays: [URL] = []
        for relay in relays {
            do {
                try await send(event: event, to: relay)
                acceptedRelays.append(relay)
            } catch {
                continue
            }
        }
        if acceptedRelays.isEmpty { throw RelayClientError.noRelayAccepted }
        return PublishedNostrEvent(event: event, acceptedRelays: acceptedRelays)
    }

    func fetchSalts(pubkey: String) async throws -> [String] {
        var salts = Set<String>()
        for relay in relays {
            let events = (try? await query(author: pubkey, kinds: [1], relay: relay)) ?? []
            for event in events where event.kind == 1 && event.pubkey == pubkey {
                salts.insert(event.content)
            }
        }
        return salts.sorted()
    }

    func fetchNotes(pubkey: String) async throws -> [NostrEvent] {
        var notesByID: [String: NostrEvent] = [:]
        for relay in relays {
            let events = (try? await query(author: pubkey, kinds: [1], limit: 100, relay: relay)) ?? []
            for event in events where event.kind == 1 && event.pubkey == pubkey {
                notesByID[event.id] = event
            }
        }
        return notesByID.values.sorted { $0.createdAt > $1.createdAt }
    }

    func fetchProfile(pubkey: String) async throws -> NostrProfileMetadata? {
        var latest: NostrEvent?
        for relay in relays {
            let events = (try? await query(author: pubkey, kinds: [0], limit: 20, relay: relay)) ?? []
            for event in events where event.kind == 0 && event.pubkey == pubkey {
                if latest == nil || event.createdAt > latest!.createdAt {
                    latest = event
                }
            }
        }
        guard let latest,
              let data = latest.content.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(NostrProfileMetadata.self, from: data)
    }

    private func send(event: NostrEvent, to relay: URL) async throws {
        let socket = URLSession.shared.webSocketTask(with: relay)
        socket.resume()
        let message = try RelayMessage.event(event)
        try await socket.send(.string(message))
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        guard let response = try await receive(socket, timeout: 4),
              case let .string(text) = response,
              let data = text.data(using: .utf8),
              let decoded = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let type = decoded.first as? String else {
            throw RelayClientError.noRelayAccepted
        }

        if type == "OK",
           decoded.count >= 4,
           let eventID = decoded[1] as? String,
           let accepted = decoded[2] as? Bool,
           eventID == event.id {
            if accepted { return }
            throw RelayClientError.relayRejected(decoded[3] as? String ?? "unknown reason")
        }

        throw RelayClientError.noRelayAccepted
    }

    private func query(author: String, kinds: [Int], limit: Int = 100, relay: URL) async throws -> [NostrEvent] {
        let subscriptionID = UUID().uuidString
        let socket = URLSession.shared.webSocketTask(with: relay)
        socket.resume()
        try await socket.send(.string(try RelayMessage.request(subscriptionID: subscriptionID, author: author, kinds: kinds, limit: limit)))

        let deadline = Date().addingTimeInterval(4)
        var events: [NostrEvent] = []
        while Date() < deadline {
            guard let message = try await receive(socket, timeout: max(0.1, deadline.timeIntervalSinceNow)) else {
                break
            }
            guard case let .string(text) = message,
                  let data = text.data(using: .utf8),
                  let decoded = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let type = decoded.first as? String else {
                continue
            }
            if type == "EOSE" {
                break
            }
            if type == "EVENT",
               decoded.count >= 3,
               let eventObject = decoded[2] as? [String: Any],
               let eventData = try? JSONSerialization.data(withJSONObject: eventObject),
               let event = try? JSONDecoder().decode(NostrEvent.self, from: eventData) {
                events.append(event)
            }
        }
        try? await socket.send(.string(try RelayMessage.close(subscriptionID: subscriptionID)))
        socket.cancel(with: .normalClosure, reason: nil)
        return events
    }

    private func receive(_ socket: URLSessionWebSocketTask, timeout: TimeInterval) async throws -> URLSessionWebSocketTask.Message? {
        try await withThrowingTaskGroup(of: URLSessionWebSocketTask.Message?.self) { group in
            group.addTask {
                try await socket.receive()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }

            let result = try await group.next() ?? nil
            group.cancelAll()
            return result
        }
    }
}

struct PublishedNostrEvent {
    let event: NostrEvent
    let acceptedRelays: [URL]
}
