import Foundation

/// This fork is a FIPS-only signer: requests come in over the FIPS mesh and
/// answers go back the same way. No Nostr relay is ever dialed, no push proxy
/// is registered, and nostrconnect:// (which names relays) is refused.
nonisolated enum FipsOnly {
    static let enabled = true

    /// Why a relay path is off, for logs and UI.
    static let refusal = "This build of Clave signs over FIPS only and never contacts a relay."

    /// A client-supplied picture URL, or nil in FIPS-only mode: fetching it
    /// would put the signer's own IP on the open internet and let any app that
    /// pairs make the phone dial a host of its choosing. The fallback avatar
    /// shows instead.
    static func remoteImageURL(_ s: String?) -> URL? {
        guard !enabled, let s else { return nil }
        return URL(string: s)
    }
}
