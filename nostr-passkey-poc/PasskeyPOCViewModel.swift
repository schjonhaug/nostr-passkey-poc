import AuthenticationServices
import Combine
import Foundation

@MainActor
final class PasskeyPOCViewModel: ObservableObject {
    enum Screen {
        case welcome
        case chooseName
        case timeline
    }

    @Published var displayName = ""
    @Published var noteDraft = ""
    @Published var notes: [NostrEvent] = []
    @Published var identity: DerivedAccount?
    @Published var screen: Screen = .welcome
    @Published var isSecurityPresented = false
    @Published var isWorking = false
    @Published var isPostingNote = false
    @Published var isLoadingNotes = false
    @Published var statusMessage = ""
    @Published var backupMnemonic: String?
    @Published var browserURL: BrowserURL?
    @Published var postCompletionID = 0

    private let passkeyService = PasskeyPRFService()
    private let relayClient = NostrRelayClient(relays: AppConfig.defaultRelays)
    private let displayNameKey = "displayName"
    private let onboardingCompleteKey = "onboardingComplete"
    private let identityPublicKeyKey = "identityPublicKeyHex"
    private let starterNoteText = "nsecs and npubs? Ain't nobody got time for that. I use passkeys for Nostr."

    var hasLocalOnboarding: Bool {
        UserDefaults.standard.bool(forKey: onboardingCompleteKey)
    }

    var trimmedDisplayName: String {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canContinueWithName: Bool {
        !trimmedDisplayName.isEmpty && !isWorking
    }

    var canPostNote: Bool {
        !noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isWorking && !isPostingNote
    }

    var titleName: String {
        trimmedDisplayName.isEmpty ? "Nostr" : trimmedDisplayName
    }

    var currentPublicKeyHex: String? {
        identity?.registryPublicKeyHex ?? UserDefaults.standard.string(forKey: identityPublicKeyKey)
    }

    init() {
        displayName = UserDefaults.standard.string(forKey: displayNameKey) ?? ""
        screen = hasLocalOnboarding ? .timeline : .welcome
        statusMessage = ""

        if hasLocalOnboarding, currentPublicKeyHex != nil {
            refreshTimelineQuietly()
        }
    }

    func getStarted() {
        if hasLocalOnboarding || passkeyService.hasLocalCredentialID {
            restoreWithPasskey()
            return
        }

        restoreOrStartSetup()
    }

    func startSetup() {
        run("") { [self] in
            _ = try await passkeyService.registerPasskeyIfNeeded()
            statusMessage = ""
            screen = .chooseName
        }
    }

    private func restoreOrStartSetup() {
        run("") { [self] in
            do {
                try await unlockIdentity(preferImmediatelyAvailableCredentials: true)
            } catch {
                if isWebCredentialsAssociationFailure(error) {
                    throw error
                }

                _ = try await passkeyService.registerPasskeyIfNeeded()
                statusMessage = ""
                screen = .chooseName
                return
            }

            try await finishRestore()
        }
    }

    func restoreWithPasskey() {
        run("") { [self] in
            try await unlockIdentity()
            try await finishRestore()
        }
    }

    private func finishRestore() async throws {
        try await loadProfileIfNeeded()
        try await refreshNotes()
        UserDefaults.standard.set(true, forKey: onboardingCompleteKey)
        screen = .timeline
        statusMessage = ""
    }

    func finishNameSelection() {
        let name = trimmedDisplayName
        guard !name.isEmpty else {
            statusMessage = "Enter a display name to continue."
            return
        }

        run("") { [self] in
            let identity = try await unlockIdentity()
            displayName = name
            _ = try await relayClient.publishProfile(displayName: name, identity: identity)
            UserDefaults.standard.set(name, forKey: displayNameKey)
            UserDefaults.standard.set(true, forKey: onboardingCompleteKey)
            try await refreshNotes()
            screen = .timeline
            statusMessage = ""
        }
    }

    func postNote() {
        let content = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            statusMessage = "Write a note first."
            return
        }

        isPostingNote = true
        statusMessage = ""
        Task {
            do {
                let identity = try await unlockIdentity()
                let published = try await relayClient.publishNote(content, identity: identity)
                noteDraft = ""
                notes.insert(published.event, at: 0)
                try await refreshNotes()
                postCompletionID += 1
            } catch {
                statusMessage = friendlyMessage(for: error)
            }
            isPostingNote = false
        }
    }

    func refreshTimeline() {
        run("Refreshing notes...") { [self] in
            try await loadProfileIfNeeded()
            try await refreshNotes(showLoading: true)
            statusMessage = notes.isEmpty ? "" : "Notes refreshed."
        }
    }

    func refreshTimelineFromPull() async {
        do {
            try await loadProfileIfNeeded()
            try await refreshNotes()
            statusMessage = notes.isEmpty ? "" : "Notes refreshed."
        } catch {
            statusMessage = friendlyMessage(for: error)
        }
    }

    private func refreshTimelineQuietly() {
        Task {
            do {
                try await loadProfileIfNeeded()
                try await refreshNotes(showLoading: true)
                statusMessage = ""
            } catch {
                statusMessage = friendlyMessage(for: error)
            }
        }
    }

    func openNote(_ note: NostrEvent) {
        guard let nevent = NIP19.nevent(
            eventID: note.id,
            relays: AppConfig.defaultRelays,
            author: note.pubkey,
            kind: note.kind
        ),
            let url = URL(string: "https://njump.me/\(nevent)") else {
            return
        }

        browserURL = BrowserURL(url: url)
    }

    func showSecurity() {
        backupMnemonic = nil
        statusMessage = ""
        isSecurityPresented = true
    }

    func closeSecurity() {
        dismissSecurity()
    }

    func dismissSecurity() {
        backupMnemonic = nil
        isSecurityPresented = false
    }

    func revealBackup() {
        run("") { [self] in
            let entropy = try await passkeyService.derivePRFOutput(salt: AppConfig.magicAccountMasterSalt)
            identity = try DeterministicDeriver.identity(accountMaster: entropy)
            if let identity {
                storePublicKey(from: identity)
            }
            backupMnemonic = try DeterministicDeriver.backupMnemonic(identityEntropy: entropy)
            statusMessage = ""
        }
    }

    @discardableResult
    private func unlockIdentity(preferImmediatelyAvailableCredentials: Bool = false) async throws -> DerivedAccount {
        if let identity { return identity }
        let entropy = try await passkeyService.derivePRFOutput(
            salt: AppConfig.magicAccountMasterSalt,
            preferImmediatelyAvailableCredentials: preferImmediatelyAvailableCredentials
        )
        let derived = try DeterministicDeriver.identity(accountMaster: entropy)
        identity = derived
        storePublicKey(from: derived)
        return derived
    }

    private func refreshNotes(showLoading: Bool = false) async throws {
        guard let publicKeyHex = currentPublicKeyHex else { return }
        if showLoading {
            isLoadingNotes = true
        }
        defer {
            if showLoading {
                isLoadingNotes = false
            }
        }
        notes = try await relayClient.fetchNotes(pubkey: publicKeyHex)
        if notes.isEmpty && noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            noteDraft = starterNoteText
        }
    }

    private func loadProfileIfNeeded() async throws {
        guard trimmedDisplayName.isEmpty, let publicKeyHex = currentPublicKeyHex else { return }
        guard let profile = try await relayClient.fetchProfile(pubkey: publicKeyHex) else { return }
        let remoteName = profile.displayName ?? profile.name ?? ""
        guard !remoteName.isEmpty else { return }
        displayName = remoteName
        UserDefaults.standard.set(remoteName, forKey: displayNameKey)
    }

    private func storePublicKey(from identity: DerivedAccount) {
        UserDefaults.standard.set(identity.registryPublicKeyHex, forKey: identityPublicKeyKey)
    }

    private func run(_ message: String, operation: @escaping () async throws -> Void) {
        isWorking = true
        statusMessage = message
        Task {
            do {
                try await operation()
            } catch {
                statusMessage = friendlyMessage(for: error)
            }
            isWorking = false
        }
    }

    private func friendlyMessage(for error: Error) -> String {
        if isPasskeyCancellation(error) {
            return ""
        }
        if isWebCredentialsAssociationFailure(error) {
            return "Passkey verification for \(AppConfig.relyingPartyID) is not ready yet. Check the Associated Domains signing setup and try again."
        }
        return error.localizedDescription
    }

    private func isPasskeyCancellation(_ error: Error) -> Bool {
        let authorizationError = error as NSError
        return authorizationError.domain == ASAuthorizationError.errorDomain &&
            authorizationError.code == ASAuthorizationError.canceled.rawValue
    }

    private func isWebCredentialsAssociationFailure(_ error: Error) -> Bool {
        let authorizationError = error as NSError
        guard authorizationError.domain == ASAuthorizationError.errorDomain,
              authorizationError.code == ASAuthorizationError.failed.rawValue else {
            return false
        }

        return authorizationError.localizedDescription.localizedCaseInsensitiveContains("webcredentials association")
    }
}
