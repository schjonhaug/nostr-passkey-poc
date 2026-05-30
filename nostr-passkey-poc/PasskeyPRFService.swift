import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

@MainActor
final class PasskeyPRFService: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    enum PasskeyError: LocalizedError {
        case noWindow
        case unsupportedPRF
        case missingPRFOutput
        case unexpectedAuthorization

        var errorDescription: String? {
            switch self {
            case .noWindow:
                return "No active window is available for passkey UI."
            case .unsupportedPRF:
                return "The created passkey does not report PRF support."
            case .missingPRFOutput:
                return "The passkey assertion did not return a PRF output."
            case .unexpectedAuthorization:
                return "The passkey operation returned an unexpected result."
            }
        }
    }

    private let credentialIDKey = "credentialID"
    private var continuation: CheckedContinuation<ASAuthorization, Error>?

    var hasLocalCredentialID: Bool {
        UserDefaults.standard.data(forKey: credentialIDKey) != nil
    }

    func registerPasskeyIfNeeded() async throws -> PasskeyRegistrationSummary {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: AppConfig.relyingPartyID)
        let request = provider.createCredentialRegistrationRequest(
            challenge: randomChallenge(),
            name: "Nostr Passkey POC",
            userID: randomChallenge()
        )
        request.userVerificationPreference = .required
        request.prf = .checkForSupport

        let authorization = try await perform(request)
        guard let registration = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialRegistration else {
            throw PasskeyError.unexpectedAuthorization
        }
        guard registration.prf?.isSupported == true else {
            throw PasskeyError.unsupportedPRF
        }

        let credentialID = registration.credentialID
        UserDefaults.standard.set(credentialID, forKey: credentialIDKey)
        return PasskeyRegistrationSummary(credentialID: credentialID)
    }

    func derivePRFOutput(salt: Data, preferImmediatelyAvailableCredentials: Bool = false) async throws -> Data {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: AppConfig.relyingPartyID)
        let request = provider.createCredentialAssertionRequest(challenge: randomChallenge())
        request.userVerificationPreference = .required
        request.prf = .inputValues(.saltInput1(salt))

        if let credentialID = UserDefaults.standard.data(forKey: credentialIDKey) {
            request.allowedCredentials = [ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: credentialID)]
        }

        let authorization = try await perform(
            request,
            preferImmediatelyAvailableCredentials: preferImmediatelyAvailableCredentials
        )
        guard let assertion = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion else {
            throw PasskeyError.unexpectedAuthorization
        }
        UserDefaults.standard.set(assertion.credentialID, forKey: credentialIDKey)
        guard let key = assertion.prf?.first else {
            throw PasskeyError.missingPRFOutput
        }
        return key.withUnsafeBytes { Data($0) }
    }

    private func perform(
        _ request: ASAuthorizationRequest,
        preferImmediatelyAvailableCredentials: Bool = false
    ) async throws -> ASAuthorization {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            if preferImmediatelyAvailableCredentials {
                controller.performRequests(options: .preferImmediatelyAvailableCredentials)
            } else {
                controller.performRequests()
            }
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        continuation?.resume(returning: authorization)
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        guard let windowScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = windowScene.windows.first(where: { $0.isKeyWindow }) else {
            return ASPresentationAnchor()
        }
        return window
    }

    private func randomChallenge() -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes)
    }
}

struct PasskeyRegistrationSummary {
    let credentialID: Data
}
