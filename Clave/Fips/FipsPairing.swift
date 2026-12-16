import Foundation

/// The FIPS form of a NIP-46 bunker link. It names no relay:
///
///     bunker://<signer-pubkey-hex>?fips=<node-npub>&fips_port=4846&secret=<s>
///
/// `fips` is the phone's FIPS node: the FIPS Node app's node, with its own
/// key (never the Nostr key). The signer is a service on that node at mesh
/// TCP `fips_port`; a client reaches it through its own FIPS node by npub,
/// over whatever peers link the two (same Wi-Fi, or the public nodes), so the
/// link carries no IP address. Pure, for tests.
nonisolated enum FipsPairing {
    /// The signer's mesh port on the phone's node (`nip46.signer`).
    static let signerPort: UInt16 = 4846

    static func bunkerURI(signerPubkey: String, nodeNpub: String, secret: String) -> String? {
        guard !nodeNpub.isEmpty else { return nil }
        var c = URLComponents()
        c.scheme = "bunker"
        c.host = signerPubkey
        c.queryItems = [
            URLQueryItem(name: "fips", value: nodeNpub),
            URLQueryItem(name: "fips_port", value: String(signerPort)),
            URLQueryItem(name: "secret", value: secret),
        ]
        return c.string
    }
}
