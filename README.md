# Nostr Passkey Proof of Concept

<img src="nostr-passkey-poc/Assets.xcassets/OnboardingIcon.imageset/OnboardingIcon.png" width="128" alt="Nostr Passkey Proof of Concept icon">

This is an iOS proof of concept for deriving deterministic secrets from a synced
passkey PRF output, using Nostr as a public salt registry.

## Screenshots

<p>
  <img src="Screenshots/onboarding.png" width="220" alt="Nostr Passkey onboarding screen">
  <img src="Screenshots/notes.png" width="220" alt="Notes screen with published Nostr notes">
  <img src="Screenshots/identity-backup.png" width="220" alt="Identity backup screen">
</p>

The app demonstrates three flows:

- first-time setup: create a PRF-capable passkey for your relying-party domain
- create: derive a project mnemonic from a salt and publish that salt to Nostr
- restore: reinstall the app, authenticate with the synced passkey, fetch salts
  from Nostr, and derive the same mnemonic again

## Configuration

The tracked project uses public placeholder values from
`Config/Project.xcconfig`:

- `APP_DEVELOPMENT_TEAM =`
- `APP_BUNDLE_IDENTIFIER = dev.example.nostrpasskeypoc`
- `PASSKEY_RELYING_PARTY_ID = example.com`

For local signing and passkey testing, copy the example override and edit it:

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Set these values in `Config/Local.xcconfig`:

- `APP_DEVELOPMENT_TEAM`: your Apple Developer Team ID
- `APP_BUNDLE_IDENTIFIER`: the bundle identifier registered for this app
- `PASSKEY_RELYING_PARTY_ID`: the domain that hosts your AASA file

`Config/Local.xcconfig` is gitignored so local team IDs, bundle identifiers, and
domains do not need to be committed.

Enable the Associated Domains capability for your App ID and make sure the app
has these entitlements after build setting expansion:

- `webcredentials:<PASSKEY_RELYING_PARTY_ID>`
- `webcredentials:<PASSKEY_RELYING_PARTY_ID>?mode=developer`

Host an Apple App Site Association file at:

```text
https://<PASSKEY_RELYING_PARTY_ID>/.well-known/apple-app-site-association
```

Expected AASA content:

```json
{"webcredentials":{"apps":["<APP_DEVELOPMENT_TEAM>.<APP_BUNDLE_IDENTIFIER>"]}}
```

Default relays:

- `wss://relay.damus.io`
- `wss://nos.lol`
- `wss://relay.primal.net`

## Core Idea

The app never stores the mnemonic. Instead, it derives it again when needed:

1. The user authenticates with the platform passkey.
2. AuthenticationServices returns a PRF output for a caller-provided salt.
3. The app treats that 32-byte PRF output as BIP39 entropy.
4. The same passkey plus the same salt produces the same mnemonic.

The salt itself is not secret. To make restore possible after app reinstall, the
app publishes each project salt as a kind-1 Nostr event from a deterministic
"salt registry" account.

## First-Time Setup

```mermaid
sequenceDiagram
    actor User
    participant App
    participant AS as AuthenticationServices
    participant iCloud as iCloud Keychain

    User->>App: Tap "Register PRF-capable passkey"
    App->>AS: Create platform credential for the configured domain with PRF support check
    AS->>User: Face ID / Touch ID / device auth
    AS->>iCloud: Store synced passkey
    AS-->>App: Credential ID + PRF support result
    App->>App: Store credential ID in UserDefaults
    App-->>User: Show passkey as linked
```

Notes:

- The stored credential ID is local convenience state only.
- After app reinstall, that local credential ID is gone, but the passkey can
  still exist in iCloud Keychain.
- The app does not currently enumerate existing passkeys on startup. It learns
  about an existing synced passkey by performing an assertion.

## Salt Registry Account

```mermaid
sequenceDiagram
    actor User
    participant App
    participant AS as AuthenticationServices

    User->>App: Tap "Derive salt registry account"
    App->>AS: Request PRF output using fixed account-master salt
    AS->>User: Face ID / Touch ID / device auth
    AS-->>App: accountMaster bytes
    App->>App: BIP39(accountMaster) -> seed
    App->>App: BIP32 derive m/44'/1237'/55'/0/0
    App->>App: Convert Nostr public key to npub
    App-->>User: Show registry npub
```

The registry account is deterministic for the passkey. It is used only to sign
and discover salt events on Nostr.

## Create And Publish

```mermaid
sequenceDiagram
    actor User
    participant App
    participant AS as AuthenticationServices
    participant Relay as Nostr relays
    participant Viewer as njump.me

    User->>App: Enter salt, e.g. "project1"
    User->>App: Tap "Derive mnemonic and publish salt"
    App->>AS: Request PRF output using salt "project1"
    AS->>User: Face ID / Touch ID / device auth
    AS-->>App: rootKey bytes
    App->>App: BIP39(rootKey) -> 12-word mnemonic
    App->>App: Derive registry account if needed
    App->>Relay: Publish signed Nostr kind-1 event containing salt
    Relay-->>App: OK true for accepted event
    App->>App: Build nevent URL with relay hints
    App-->>User: Show mnemonic, event ID, relay count, and open-event button
    User->>App: Tap "Open published event"
    App->>Viewer: Open https://njump.me/nevent... in in-app browser
```

Important behavior:

- Publish succeeds only if at least one relay returns `OK: true`.
- The event viewer link uses a NIP-19 `nevent` with relay hints so the viewer
  knows where to look for the fresh event.

## Restore After Reinstall

```mermaid
sequenceDiagram
    actor User
    participant App
    participant AS as AuthenticationServices
    participant iCloud as iCloud Keychain
    participant Relay as Nostr relays

    User->>App: Reinstall app
    User->>App: Tap "Fetch salts from Nostr"
    App->>AS: Request PRF output using fixed account-master salt
    AS->>iCloud: Find synced passkey for the configured domain
    AS->>User: Face ID / Touch ID / device auth
    AS-->>App: accountMaster bytes
    App->>App: Re-derive registry public key
    App->>Relay: Query kind-1 events by registry public key
    Relay-->>App: Salt events
    App-->>User: Show discovered salts

    User->>App: Select salt and tap "Restore selected salt"
    App->>AS: Request PRF output using selected salt
    AS->>User: Face ID / Touch ID / device auth
    AS-->>App: rootKey bytes
    App->>App: BIP39(rootKey) -> same 12-word mnemonic
    App-->>User: Show restored mnemonic and fingerprint
```

Restore depends on three pieces being stable:

- same passkey synced in iCloud Keychain
- same relying-party domain
- same project salt from Nostr

## Troubleshooting

If passkey association fails:

- Verify the live AASA file contains the current app identifier.
- Verify the app target entitlement expands to the configured
  `webcredentials:<PASSKEY_RELYING_PARTY_ID>` domain.
- Regenerate or refresh the provisioning profile after enabling Associated
  Domains for the App ID.
- On a development phone, enable `Settings > Developer > Associated Domains
  Development`.
- Delete and reinstall the app after entitlement/profile changes.

If the event viewer says "no event found":

- Publish again with the current build.
- Confirm the app shows at least one accepted relay.
- Use the `Open published event` button generated after the successful publish.
