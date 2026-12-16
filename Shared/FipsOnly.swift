import Foundation

/// This fork is a FIPS-only signer: requests come in over the FIPS mesh and
/// answers go back the same way. No Nostr relay is ever dialed, no push proxy
/// is registered, and nostrconnect:// (which names relays) is refused.
nonisolated enum FipsOnly {
    static let enabled = true

    /// Why a relay path is off, for logs and UI.
    static let refusal = "This build of Clave signs over FIPS only and never contacts a relay."
}
